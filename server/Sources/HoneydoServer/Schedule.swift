import AppSync
import AppSyncServer
import Foundation
import HoneydoSync
import SQLiteNIO

// What a notification tells, as the `notifications` table names it.
enum NotificationKind: String, Sendable {
  // The task is due.
  case due
  // It starts.
  case start
  // Another time that someone chose for it came.
  case chosen
  // A snooze ended.
  case snoozed
  // The other person assigned it.
  case assigned
  // The person it was assigned to finished it, rather than whoever assigned it.
  case done
}

// How long after its time a notification still goes, and how long the table remembers one, in
// milliseconds.
let notificationLife = 24 * 3_600_000

extension Migration {
  // The phones that get notifications, what waits to be sent, and what the badges count.
  static let notificationTables = Migration(
    """
    CREATE TABLE devices (
      install TEXT PRIMARY KEY NOT NULL,
      person TEXT NOT NULL,
      token TEXT NOT NULL UNIQUE,
      environment TEXT NOT NULL,
      topic TEXT NOT NULL,
      time_zone TEXT NOT NULL,
      badge INTEGER NOT NULL
    ) WITHOUT ROWID
    """,
    """
    CREATE TABLE notifications (
      task TEXT NOT NULL,
      time INTEGER NOT NULL,
      kind TEXT NOT NULL,
      person TEXT NOT NULL,
      sent INTEGER NOT NULL DEFAULT 0,
      PRIMARY KEY (task, time)
    ) WITHOUT ROWID
    """,
    "CREATE INDEX notifications_by_time ON notifications (sent, time)",
    // One request to Apple for one phone: a notification's, or with no task, the badge's.
    """
    CREATE TABLE pushes (
      id INTEGER PRIMARY KEY,
      install TEXT NOT NULL,
      task TEXT,
      time INTEGER,
      kind TEXT,
      tries INTEGER NOT NULL DEFAULT 0,
      next_try INTEGER NOT NULL,
      expires INTEGER NOT NULL
    )
    """,
    // `due` keeps a date as text and a time as a number.
    """
    CREATE TABLE due_tasks (
      task TEXT PRIMARY KEY NOT NULL,
      person TEXT NOT NULL,
      due NOT NULL
    ) WITHOUT ROWID
    """,
    // When a backup was last restored.
    """
    CREATE TABLE restores (
      singleton INTEGER PRIMARY KEY CHECK (singleton = 1),
      time INTEGER NOT NULL
    )
    """
  )

  // When a repeating task's dates pass to a turn that nothing has written yet, so what it calls for is
  // worked out again.
  static let turnTable = Migration(
    """
    CREATE TABLE turns (
      task TEXT PRIMARY KEY NOT NULL,
      time INTEGER NOT NULL
    ) WITHOUT ROWID
    """
  )
}

// A time that a task calls for a reminder at.
struct Reminder {
  let kind: NotificationKind
  // For a repeating task, the date of the turn it is for.
  let turn: Day?
}

extension SyncRecord {
  // Whether the server knows enough of a task to tell anyone of it, and nobody deleted it.
  fileprivate var isLive: Bool { !isDeleted && fields[.title] != nil && id(.list) != nil }

  fileprivate var isCompleted: Bool { integer(.completedAt) != nil }

  fileprivate var isOpen: Bool { isLive && !isCompleted }

  // The times that the task calls for a reminder at, by the switches of its own. Each needs the
  // latest write it rests on to come before it, so a time set in the past, or a task put back after
  // its time, whether it was completed or deleted, reminds nobody.
  //
  // A repeating task whose missed turns make way for the next, or add up, calls for those of each
  // turn that hasn't made way, up to the next one with none that has come, or the one after a moved
  // turn. `next` is when to work them out again.
  func reminders(since restore: Int, at now: Int) -> (all: [Int: Reminder], next: Int?) {
    guard isOpen else { return ([:], nil) }
    let (written, rule) = (writtenTurn, repeats)
    var reminders: [Int: Reminder] = [:]
    func remind(_ kind: NotificationKind, of turn: Day?, at time: Int, resting fields: [FieldName])
    {
      guard time >= restore, reminders[time] == nil else { return }
      let latest = ([.list, .completedAt] + fields).compactMap { self.fields[$0]?.clock.madeAt }
      guard latest.allSatisfy({ $0 < time }) else { return }
      reminders[time] = Reminder(kind: kind, turn: turn)
    }
    // Those still ahead when someone put the task back, if it was ever deleted. A snooze can be of one that
    // came before.
    func sincePutBack() -> [Int: Reminder] {
      guard let time = self.fields[.deleted]?.clock.time else { return reminders }
      return reminders.filter { $0.key > time }
    }
    // Adds a turn's, and returns the first of the times it has.
    func remind(of turn: Turn, on day: Day?, until end: Date?) -> Int? {
      var times: [(kind: NotificationKind, time: Int, resting: [FieldName])] = []
      if bool(.notifyWhenDue), case .time(let time) = turn.due {
        times.append((.due, time, [.due, .notifyWhenDue]))
      }
      if bool(.notifyWhenStarts), case .time(let time) = turn.start {
        times.append((.start, time, [.start, .notifyWhenStarts]))
      }
      if let time = turn.notifyAt { times.append((.chosen, time, [.notifyAt])) }
      for (kind, time, resting) in times where end.map({ time < $0.milliseconds }) ?? true {
        // The dates of a later turn rest on all of the first one's.
        let others: [FieldName] =
          turn == written ? [] : Turn.dates + [.movedFrom, .usual, .repeats]
        remind(kind, of: day, at: time, resting: resting + others)
      }
      return times.map(\.time).min()
    }
    let today = rule?.day(of: turn(at: Date(milliseconds: now)))
    guard let rule, today != nil else {
      _ = remind(of: written, on: nil, until: nil)
      // A task in a project has no times of its own.
      if projectID == nil, let time = integer(.snoozedUntil) {
        remind(.snoozed, of: nil, at: time, resting: [.snoozedUntil])
      }
      return (sincePutBack(), nil)
    }
    var next = rule.nextChange(from: written, after: Date(milliseconds: now))?.milliseconds
    for stay in rule.stays(from: written) {
      if let end = stay.ends, end.milliseconds <= now { continue }
      let first = remind(of: stay.turn, on: stay.day, until: stay.ends)
      if let first, first > now { next = min(first, next ?? first) }
      // The times of one that was moved don't say whether, or when, the next turn has any.
      guard rule.usual(of: stay.turn) == stay.turn else { continue }
      guard let first, first <= now else { break }
    }
    if let time = integer(.snoozedUntil), let snoozed = fields[.snoozedUntil]?.clock.time {
      // It is of the last reminder that came before, which can be the next turn's.
      let last = reminders.filter { $0.key <= snoozed && !wasDeleted(at: $0.key) }
        .max { $0.key < $1.key }
      remind(.snoozed, of: last?.value.turn ?? today, at: time, resting: [.snoozedUntil])
    }
    return (sincePutBack(), next)
  }

  // Whether the task, which is back by now, was deleted at a time, when nothing reminded of it. Only its
  // latest deletion counts, and none by an older build, which doesn't say when it was.
  private func wasDeleted(at time: Int) -> Bool {
    guard let deletion = fields[.deletedBy]?.clock.time, let putBack = fields[.deleted]?.clock.time
    else { return false }
    return deletion < time && time <= putBack
  }

  // Whether what completed a project's task was there before something cleared it, and so was told of then.
  // Putting a repeating project back on its last turn gives its tasks back what they had, and one may have left
  // the project by the time the server hears, which leaves `project` written.
  fileprivate func isGivenBack(since before: SyncRecord?) -> Bool {
    guard fields[.project] != nil, let completion = integer(.completedAt),
      let clearing = before?.fields[.completedAt]?.clock.time
    else { return false }
    return completion < clearing
  }

  // When the task was done the last time that is known, or nil if it never was. The end of a project's turn
  // clears `completedAt` on its tasks, whose `turnChecks` then hold it.
  fileprivate var lastDone: Int? { lastDone(in: turnChecks.ended) }

  // The same without what was done in a turn that was skipped or made way, which nobody can take back.
  fileprivate var lastUndoable: Int? { lastDone(in: turnChecks.turns) }

  private func lastDone(in turns: [TurnChecks.Turn]) -> Int? {
    ([integer(.completedAt), history.done.last] + turns.map(\.completedAt))
      .compactMap(\.self).max()
  }

  // When the last write came that is known to have completed it, or nil if none is. One that cleared it since
  // leaves `completedBy`, which older builds don't write.
  fileprivate var lastCompletion: Int? {
    let written: [FieldName] = isCompleted ? [.completedAt, .completedBy] : [.completedBy]
    return ([lastDone] + written.map { fields[$0]?.clock.time }).compactMap(\.self).max()
  }

  // When the turn that a repeating project was on at a time began, as far as its record tells, or nil. Its dates
  // can be of a later one by now, whether that was finished, skipped, or moved. Those were written then, and
  // `itemHistory` has each earlier turn that made way with something checked off.
  fileprivate func turnStart(at time: Int) -> Int? {
    guard let rule = repeats else { return nil }
    let date = Date(milliseconds: time)
    let missed = (itemHistory?.keys ?? [])
      .compactMap { key in
        if case .missed(let day) = key { day } else { nil }
      }
    // The latest first, since there can be thousands.
    let madeWay = missed.sorted(by: >).lazy
      .compactMap { rule.missed(from: rule.moved(writtenTurn, to: $0), by: date).first?.ends }
      .first
    return [dateWritten, tookOver(at: date)?.milliseconds, madeWay?.milliseconds]
      .compactMap(\.self).filter { $0 <= time }.max()
  }

  // The turn that a notification of a repeating task is about, or nil for an ordinary task's.
  func turn(of time: Int, at now: Int) -> PushTurn? {
    let day =
      reminders(since: 0, at: now).all[time]?.turn
      ?? repeats?.day(of: turn(at: Date(milliseconds: now)))
    return day.map { PushTurn(day: $0, written: dateWritten) }
  }
}

extension Transaction {
  // Brings a task's notifications up to date once a push has changed it, and adds those that go at
  // once.
  func schedule(_ change: RecordChange) async throws {
    let (before, task, now) = (change.before, change.after, change.arrival.time)
    let restore = try await lastRestore()
    // Whether the push brought this field's latest write, made since any restore, which may
    // otherwise bring back one that the server has told of already.
    func isNew(_ field: FieldName) -> Bool {
      guard let write = task.fields[field], write.clock.time >= restore else { return false }
      guard let last = before?.fields[field] else { return true }
      return write.clock > last.clock
    }
    // Whether whoever the task is assigned to had something to do with a write, rather than its person
    // from before. Only an assignment writes `notifyNow`, and each one does. Taking a task out of a
    // project writes `list` too, though it stays assigned as it was, and hiding one, `assignedBy`.
    func isSinceAssigned(_ field: FieldName) -> Bool {
      guard let write = task.fields[field] else { return false }
      return task.fields[.notifyNow].map { write.clock > $0.clock } ?? true
    }
    let isAssignment = task.fields[.notifyNow]?.clock != before?.fields[.notifyNow]?.clock
    try await update(
      task,
      at: now,
      restore: restore,
      isAssignment: isAssignment,
      isPutBack: (task.lastDone ?? 0) < (before?.lastUndoable ?? 0)
    )
    guard let person = task.id(.list), let assigner = task.assigner else { return }
    if task.isOpen, task.bool(.notifyNow), isNew(.notifyNow) {
      try await notify(person, .assigned, of: task, at: now)
    }
    guard task.isLive, task.bool(.notifyWhenDone) else { return }
    // Checking off a repeating task writes its history, and an older build only `completedAt`, which
    // the next phone to see it moves into the history without a second notification. Whoever assigned
    // the task isn't told of what they did themselves.
    let completions: [FieldName] = task.isCompleted ? [.completedAt, .history] : [.history]
    var isDone =
      task.timesDone > before?.timesDone ?? 0 && !task.isGivenBack(since: before)
      && task.completer?.id != assigner
      && completions.contains { isNew($0) && isSinceAssigned($0) }
    if !isDone {
      let assignment = task.fields[.notifyNow]?.clock.time ?? 0
      isDone = try await isDoneInNewTurn(
        change,
        after: max(restore, assignment),
        besides: assigner
      )
    }
    if isDone { try await notify(assigner, .done, of: task, at: now) }
  }

  // Whether someone besides this person completed a project's task, after a time, and the server hadn't heard of
  // it. If the turn has ended since, only `turnChecks` tells, or when another phone ended it and synced first,
  // only what the push brought, which lost to that phone's writes. The same push may have moved the task out of
  // that project, and brings the project's record before the task's or after it.
  private func isDoneInNewTurn(
    _ change: RecordChange,
    after time: Int,
    besides person: UUID
  ) async throws -> Bool {
    let (before, task) = (change.before, change.after)
    guard task.fields[.project] != nil else { return false }
    let turns = task.turnChecks.ended + change.pushed.turnChecks.ended
    var completions = turns.filter { $0.completer?.id != person }.compactMap(\.completedAt)
    for copy in [task, change.pushed] where copy.completer(in: .completedAt)?.id != person {
      if let completion = copy.integer(.completedAt) { completions.append(completion) }
    }
    // The server heard of those from before the last write that it knew to complete the task. Someone may have put
    // the task back since, and a phone that hasn't heard keeps one when it finishes the project.
    let known = before?.lastCompletion ?? 0
    completions.removeAll { $0 <= max(time, known) }
    guard let latest = completions.max() else { return false }
    let written = before?.fields[.completedAt]?.clock.time ?? 0
    if known == 0 || (before?.isCompleted != true && latest > written) { return true }
    // The server had the task completed then, as when a turn made way, or another phone cleared it later, not
    // having heard. So it counts only if a turn ended in between. What the server knew of counts for the turn that
    // it was written in, which can be later than the one it was done in, as when it came into the project done.
    if turns.contains(where: { known < $0.done && $0.done <= latest }) { return true }
    for id in Set([before?.projectID, task.projectID].compactMap(\.self)) {
      guard let project = try await record(.task, id) else { continue }
      if completions.contains(where: { project.turnStart(at: $0) ?? 0 > known }) { return true }
    }
    return false
  }

  // Brings every task's notifications up to date, as when the server starts, since a release from
  // before it had any may have run meanwhile.
  func scheduleAll(at now: Int) async throws {
    let restore = try await lastRestore()
    for task in try await records(.task) {
      try await update(task, at: now, restore: restore)
      try await countDue(task, at: now)
    }
  }

  // Brings up to date the repeating tasks that the time alone has moved to another turn.
  func passTurns(at now: Int) async throws {
    let restore = try await lastRestore()
    for row in try await execute("SELECT task FROM turns WHERE time <= ?", [.integer(now)]) {
      guard let id = row.column("task")?.string.flatMap(UUID.init(uuidString:)),
        let task = try await record(.task, id)
      else { throw NotificationError.unreadableRow }
      try await update(task, at: now, restore: restore)
      try await countDue(task, at: now)
    }
  }

  // When a repeating task next passes to another turn, or nil when none does on its own.
  func nextTurn() async throws -> Int? {
    try await execute("SELECT min(time) AS time FROM turns").first?.column("time")?.integer
  }

  // Drops what a task no longer calls for, and adds the reminders it now does.
  private func update(
    _ task: SyncRecord,
    at now: Int,
    restore: Int,
    isAssignment: Bool = false,
    isPutBack: Bool = false
  ) async throws {
    let id = SQLiteData.text(task.id.uuidString)
    let (reminders, next) = task.reminders(since: restore, at: now)
    if let next {
      try await execute("REPLACE INTO turns (task, time) VALUES (?, ?)", [id, .integer(next)])
    } else {
      try await execute("DELETE FROM turns WHERE task = ?", [id])
    }
    var known: Set<Int> = []
    for row in try await execute(
      "SELECT time, kind, person, sent FROM notifications WHERE task = ?",
      [id]
    ) {
      guard let time = row.column("time")?.integer, let sent = row.column("sent")?.bool,
        let person = row.column("person")?.string.flatMap(UUID.init(uuidString:)),
        let kind = row.column("kind")?.string.flatMap(NotificationKind.init(rawValue:))
      else { throw NotificationError.unreadableRow }
      let isWanted =
        switch kind {
        case .due, .start, .chosen, .snoozed:
          reminders[time]?.kind == kind && person == task.id(.list)
        case .assigned:
          !isAssignment && task.isOpen && task.assigner != nil && task.bool(.notifyNow)
            && person == task.id(.list)
        case .done:
          !isAssignment && !isPutBack && task.isLive && task.bool(.notifyWhenDone)
            && person == task.assigner
        }
      // One sent to someone else, as before the task was assigned, told its person nothing.
      if isWanted || (sent && person == task.id(.list)) { known.insert(time) }
      if isWanted { continue }
      try await execute("DELETE FROM pushes WHERE task = ? AND time = ?", [id, .integer(time)])
      if sent { continue }
      try await execute(
        "DELETE FROM notifications WHERE task = ? AND time = ?",
        [id, .integer(time)]
      )
    }
    guard let person = task.id(.list) else { return }
    for (time, reminder) in reminders
    where !known.contains(time) && time + notificationLife > now {
      try await add(reminder.kind, of: task, at: time, to: person)
    }
  }

  // Adds a notification that goes at once, at the latest time up to `now` that no other of the
  // task's has.
  private func notify(
    _ person: UUID,
    _ kind: NotificationKind,
    of task: SyncRecord,
    at now: Int
  ) async throws {
    let taken = try await execute(
      "SELECT time FROM notifications WHERE task = ? AND time <= ?",
      [.text(task.id.uuidString), .integer(now)]
    )
    .compactMap { $0.column("time")?.integer }
    var time = now
    while taken.contains(time) { time -= 1 }
    try await add(kind, of: task, at: time, to: person)
  }

  // Adds a notification, in place of any that went to someone else at that time.
  private func add(
    _ kind: NotificationKind,
    of task: SyncRecord,
    at time: Int,
    to person: UUID
  ) async throws {
    try await execute(
      "REPLACE INTO notifications (task, time, kind, person) VALUES (?, ?, ?, ?)",
      [
        .text(task.id.uuidString), .integer(time), .text(kind.rawValue), .text(person.uuidString),
      ]
    )
  }

  // Records when a backup was restored, whose waiting notifications from before then may have been
  // sent, and drops every phone, any of which may have changed hands since. What nothing used in the
  // backup may have been used since, so its time starts over.
  func restored(at time: Int) async throws {
    try await execute("DELETE FROM pushes")
    try await execute("DELETE FROM devices")
    try await execute("DELETE FROM notifications WHERE sent = 0 AND time < ?", [.integer(time)])
    try await execute("DELETE FROM unused_templates")
    try await execute("REPLACE INTO restores (singleton, time) VALUES (1, ?)", [.integer(time)])
  }

  // When a backup was last restored, before which nothing is told and for a week after which nothing
  // expires, or 0.
  func lastRestore() async throws -> Int {
    try await execute("SELECT time FROM restores").first?.column("time")?.integer ?? 0
  }

  // Marks each notification whose time has come as sent, and queues it for each phone of its
  // person's. One that nothing could send within its day is dropped.
  func queueNotifications(at now: Int) async throws {
    let old = SQLiteData.integer(now - notificationLife)
    try await execute("DELETE FROM notifications WHERE time <= ?", [old])
    try await execute("DELETE FROM pushes WHERE expires <= ?", [.integer(now)])
    try await execute(
      """
      INSERT INTO pushes (install, task, time, kind, next_try, expires)
      SELECT install, task, time, kind, time, time + ? FROM notifications JOIN devices USING (person)
      WHERE sent = 0 AND time <= ? ORDER BY time
      """,
      [.integer(notificationLife), .integer(now)]
    )
    try await execute(
      "UPDATE notifications SET sent = 1 WHERE sent = 0 AND time <= ?",
      [.integer(now)]
    )
  }

  // When the next notification comes, or nil when none waits.
  func nextNotification() async throws -> Int? {
    try await execute("SELECT min(time) AS time FROM notifications WHERE sent = 0").first?
      .column("time")?
      .integer
  }

  // Keeps what the badges count of a task: an open one with a due date, once however many of its turns
  // were missed.
  func countDue(_ task: SyncRecord, at now: Int) async throws {
    let due: SQLiteData? =
      switch task.turn(at: Date(milliseconds: now)).due {
      case .time(let time): .integer(time)
      case .day(let day): .text(day.text)
      case nil: nil
      }
    guard task.isOpen, let due, let person = task.id(.list) else {
      try await execute("DELETE FROM due_tasks WHERE task = ?", [.text(task.id.uuidString)])
      return
    }
    try await execute(
      "REPLACE INTO due_tasks (task, person, due) VALUES (?, ?, ?)",
      [.text(task.id.uuidString), .text(person.uuidString), due]
    )
  }
}

enum NotificationError: Error {
  case unreadableRow
}
