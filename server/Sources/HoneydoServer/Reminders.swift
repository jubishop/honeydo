import AppSync
import Foundation
import HoneydoSync

// A time that a task calls for a reminder at.
struct Reminder {
  let kind: NotificationKind
  // For a repeating task, the date of the turn it is for.
  let turn: Day?
  // When that turn, or an ordinary task, is due.
  let due: Due?
}

// A turn whose last reminder an interval repeats, until the next one's takes over.
private struct Chain {
  let turn: Day?
  let due: Due?
  // When that reminder comes.
  let first: Int
  // When the turn makes way for the next, or nil when it stays until it is done.
  let ends: Int?
}

extension SyncRecord {
  // The times that the task calls for a reminder at, by the switches of its own. Each needs the
  // latest write it rests on to come before it, so a time set in the past, or a task put back after
  // its time, whether it was completed or deleted, reminds nobody.
  //
  // A repeating task whose missed turns make way for the next, or add up, calls for those of each
  // turn that hasn't made way, up to the next one with none that has come, or the one after a moved
  // turn. Of the repeats of an interval, it calls for the latest and the next. `next` is when to work
  // them out again.
  func reminders(
    since restore: Int,
    at now: Int,
    where zone: PersonZone?
  ) -> (all: [Int: Reminder], next: Int?) {
    guard isOpen else { return ([:], nil) }
    let (written, rule) = (writtenTurn, repeats)
    var reminders: [Int: Reminder] = [:]
    var chains: [Chain] = []
    func remind(
      _ kind: NotificationKind,
      of turn: Day?,
      due: Due?,
      at time: Int,
      resting fields: [FieldName]
    ) {
      guard time >= restore, reminders[time] == nil else { return }
      let latest = ([.list, .completedAt] + fields).compactMap { self.fields[$0]?.clock.madeAt }
      guard latest.allSatisfy({ $0 < time }) else { return }
      reminders[time] = Reminder(kind: kind, turn: turn, due: due)
    }
    // Those still ahead when someone put the task back, if it was ever deleted. A snooze can be of one that
    // came before.
    func sincePutBack() -> [Int: Reminder] {
      guard let time = self.fields[.deleted]?.clock.time else { return reminders }
      return reminders.filter { $0.key > time }
    }
    // Adds a turn's, and returns the times it has.
    func remind(of turn: Turn, on day: Day?, until end: Date?) -> [Int] {
      var times: [(kind: NotificationKind, time: Int, resting: [FieldName])] = []
      if bool(.notifyWhenDue), case .time(let time) = turn.due {
        times.append((.due, time, [.due, .notifyWhenDue]))
      }
      if bool(.notifyWhenStarts), case .time(let time) = turn.start {
        times.append((.start, time, [.start, .notifyWhenStarts]))
      }
      if let time = turn.notifyAt { times.append((.chosen, time, [.notifyAt])) }
      let coming = times.filter { time in end.map { time.time < $0.milliseconds } ?? true }
      for (kind, time, resting) in coming {
        // The dates of a later turn rest on all of the first one's.
        let others: [FieldName] =
          turn == written ? [] : Turn.dates + [.movedFrom, .usual, .repeats]
        remind(kind, of: day, due: turn.due, at: time, resting: resting + others)
      }
      if let last = coming.map(\.time).max() {
        chains.append(Chain(turn: day, due: turn.due, first: last, ends: end?.milliseconds))
      }
      return times.map(\.time)
    }
    // Adds the repeats, and returns when they next change.
    func remindAgain(after snooze: Int?) -> Int? {
      guard let interval = remindInterval else { return nil }
      let takeover = chains.map(\.first).filter { $0 > now }.min()
      let found = interval.repeats(of: chains, around: now, after: snooze, where: zone)
      guard let found else { return takeover }
      let resting: [FieldName] =
        Turn.dates + [
          .movedFrom, .usual, .repeats, .notifyWhenDue, .notifyWhenStarts, .remindEvery,
          .snoozedUntil, .project,
        ]
      // One of a pause elsewhere would have come at another time.
      let since = interval.pauses ? zone?.since ?? 0 : 0
      for time in [found.last, found.next].compactMap(\.self) where time > since {
        remind(.chosen, of: found.chain.turn, due: found.chain.due, at: time, resting: resting)
      }
      return [takeover, found.next].compactMap(\.self).min()
    }
    let today = rule?.day(of: turn(at: Date(milliseconds: now)))
    // A task in a project has no times of its own.
    let snooze = projectID == nil ? integer(.snoozedUntil) : nil
    guard let rule, today != nil else {
      _ = remind(of: written, on: nil, until: nil)
      if let snooze {
        remind(.snoozed, of: nil, due: written.due, at: snooze, resting: [.snoozedUntil])
      }
      let next = remindAgain(after: snooze)
      return (sincePutBack(), next)
    }
    var next = rule.nextChange(from: written, after: Date(milliseconds: now))?.milliseconds
    for stay in rule.stays(from: written) {
      if let end = stay.ends, end.milliseconds <= now { continue }
      let first = remind(of: stay.turn, on: stay.day, until: stay.ends).min()
      if let first, first > now { next = min(first, next ?? first) }
      // The times of one that was moved don't say whether, or when, the next turn has any.
      guard rule.usual(of: stay.turn) == stay.turn else { continue }
      guard let first, first <= now else { break }
    }
    if let snooze, let snoozed = fields[.snoozedUntil]?.clock.time {
      // It is of the last reminder that came before, which can be the next turn's.
      let last = reminders.filter { $0.key <= snoozed && !wasDeleted(at: $0.key) }
        .max { $0.key < $1.key }
      let again = remindInterval?.repeats(of: chains, around: snoozed, after: nil, where: zone)
      let isOfRepeat = again?.last.map { $0 > last?.key ?? 0 } ?? false
      remind(
        .snoozed,
        of: isOfRepeat ? again?.chain.turn : last?.value.turn ?? today,
        due: isOfRepeat ? again?.chain.due : last?.value.due,
        at: snooze,
        resting: [.snoozedUntil]
      )
    }
    next = [next, remindAgain(after: snooze)].compactMap(\.self).min()
    return (sincePutBack(), next)
  }

  // Whether the task, which is back by now, was deleted at a time, when nothing reminded of it. Only its
  // latest deletion counts, and none by an older build, which doesn't say when it was.
  private func wasDeleted(at time: Int) -> Bool {
    guard let deletion = fields[.deletedBy]?.clock.time, let putBack = fields[.deleted]?.clock.time
    else { return false }
    return deletion < time && time <= putBack
  }

  // What a notification at one of the task's times is about, or what the task is on now for one that no
  // longer is.
  func reminder(of kind: NotificationKind, at time: Int, now: Int, where zone: PersonZone?)
    -> Reminder
  {
    if let reminder = reminders(since: 0, at: now, where: zone).all[time] { return reminder }
    let turn = turn(at: Date(milliseconds: now))
    return Reminder(kind: kind, turn: repeats?.day(of: turn), due: turn.due)
  }
}

extension RemindInterval {
  // The last repeat of a task's reminders to come by a time, and the next, of the latest turn whose own have
  // all come by then, or nil before any turn's have. A snooze holds them back until it ends. Hours count on
  // from there, and the rest keep their usual times.
  fileprivate func repeats(
    of chains: [Chain],
    around time: Int,
    after snooze: Int?,
    where zone: PersonZone?
  ) -> (chain: Chain, last: Int?, next: Int?)? {
    guard let chain = chains.last(where: { $0.first <= time }) else { return nil }
    let held = max(chain.first, snooze ?? chain.first)
    let times = repeats(
      around: max(time, held),
      from: unit == .hour ? held : chain.first,
      in: zone?.calendar ?? calendar
    )
    return (
      chain, times.last.flatMap { $0 > held ? $0 : nil },
      chain.ends.map { times.next < $0 } ?? true ? times.next : nil
    )
  }
}
