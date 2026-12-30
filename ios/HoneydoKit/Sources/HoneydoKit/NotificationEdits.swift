import AppSync
import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync

// What the person's notifications ask of their tasks.
extension Household {
  // Completes a task or snoozes its reminder, as a notification's button says. The notification can
  // come before the phone has the task, which the write then waits for on the server. One that is
  // done, gone, or on the other person's list by now stays as it is, and so does a repeating one that
  // has moved on from the notification's `turn`. `time` is when the button was pressed, if not now: its
  // edit is as old as that among others, and a snooze counts from then. `wasHeld` says that the phone had
  // the task before it synced, so one that it lacks now is hidden from it. Returns whether it changed the
  // task.
  @discardableResult
  func perform(
    _ action: NotificationAction,
    on id: UUID,
    turn: PushTurn? = nil,
    at time: Date? = nil,
    wasHeld: Bool = false
  ) throws -> Bool {
    var store = store
    if let time {
      // Without a device, the phone keeps its ID.
      store = try PhoneStore(honeydo, writer: store.writer, device: nil, time: .fixed(time))
    }
    return try store.edit { edit in
      let record = try edit.fetch(.task, id)
      if let record {
        // A task whose project went has gone with it.
        guard let held = try fetchTask(id, in: edit.db),
          held.awaits(edit.member, on: turn, at: Date(milliseconds: edit.now)),
          action == .done || held.project == nil
        else { return false }
        // Without the whole task, as when it has yet to arrive, a phone can't tell what comes next.
        if action == .done, let rule = record.repeats,
          TaskItem(held, holding: [], at: now, in: calendar) != nil
        {
          try checkOff(
            held,
            by: rule,
            at: edit.now,
            completer: Person(id: edit.member),
            from: turn,
            in: &edit
          )
          return true
        }
        if held.project != nil {
          let now = Date(milliseconds: edit.now)
          try keepMissedTurns(of: held, by: now, in: &edit)
          keepPassedTurn(of: held, by: now, in: &edit)
        }
      } else if wasHeld {
        return false
      }
      let values: [FieldName: FieldValue] =
        switch action {
        case .done: Self.completion(in: edit)
        case .inAnHour: [.snoozedUntil: .integer(edit.now + 3_600_000)]
        case .tomorrow: [.snoozedUntil: .integer(tomorrowMorning(after: edit.now))]
        }
      edit.write(.task, id, values)
      if action == .done, let record { try makeNext(after: record, at: edit.now, in: &edit) }
      return true
    }
  }

  // 8:00 AM of the day after this one where the phone is, in milliseconds since the Unix epoch.
  private func tomorrowMorning(after time: Int) -> Int {
    let now = Date(milliseconds: time)
    guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
      let morning = calendar.date(bySettingHour: 8, minute: 0, second: 0, of: tomorrow)
    else { preconditionFailure("The calendar has no tomorrow") }
    return morning.milliseconds
  }

  // Whether a notification still calls for anything, or says what the person would want to know. One
  // whose task the phone doesn't have yet does, but not one whose task has just `left` their list.
  func isCurrent(
    _ notification: NotificationContent,
    without left: Set<UUID> = [],
    in db: Database
  ) throws -> Bool {
    guard notification.category != .done, let person = try Self.person(db) else { return true }
    guard try RecordColumns.fetch(.task, id: notification.task, in: db) != nil else {
      return !left.contains(notification.task)
    }
    return try fetchTask(notification.task, in: db)?
      .awaits(person.id, on: notification.turn, at: now) == true
  }

  // How many open tasks of the person's own are due today or overdue, for the app's icon, whether or
  // not they have started.
  func dueCount(in db: Database) throws -> Int {
    guard let person = try Self.person(db) else { return 0 }
    let today = Day(now, in: calendar)
    let list = try list(of: person, in: db)
    return (list.open + list.upcoming)
      .count { task in
        guard let due = task.due else { return false }
        return due.day(in: calendar) <= today
      }
  }
}

extension HeldTask {
  // Whether the task is open and on this person's list, as far as the phone knows, with a repeating
  // one's `turn` still to do.
  fileprivate func awaits(_ person: UUID, on turn: PushTurn?, at now: Date) -> Bool {
    guard !record.isDeleted, completedAt(at: now) == nil, (list?.id ?? person) == person else {
      return false
    }
    guard let turn, let rule = record.repeats, let day = rule.day(of: record.turn(at: now)) else {
      return true
    }
    // The phone has yet to hear of the date that the server went by, which can be an earlier one.
    if turn.written > record.dateWritten { return true }
    switch rule.basis {
    case .schedule: return turn.day >= day
    // Done early, its next turn can come on the same day or sooner.
    case .done: return turn == PushTurn(day: day, written: record.dateWritten)
    }
  }
}
