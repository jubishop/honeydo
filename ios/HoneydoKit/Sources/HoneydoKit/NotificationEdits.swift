import AppSync
import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync

// What the person's notifications ask of their tasks.
extension Household {
  // Completes a task or snoozes its reminder, as a notification's button says. The notification can
  // come before the phone has the task, which the write then waits for on the server. One that is
  // done, gone, or on the other person's list by now stays as it is. `time` is when the button was
  // pressed, if not now: its edit is as old as that among others, and a snooze counts from then.
  func perform(_ action: NotificationAction, on id: UUID, at time: Date? = nil) throws {
    var store = store
    if let time {
      // Without a device, the phone keeps its ID.
      store = try PhoneStore(honeydo, writer: store.writer, device: nil, time: .fixed(time))
    }
    try store.edit { edit in
      if let task = try edit.fetch(.task, id), !task.awaits(edit.member) { return }
      let value: (FieldName, Int) =
        switch action {
        case .done: (.completedAt, edit.now)
        case .inAnHour: (.snoozedUntil, edit.now + 3_600_000)
        case .tomorrow: (.snoozedUntil, tomorrowMorning(after: edit.now))
        }
      edit.write(.task, id, [value.0: .integer(value.1)])
    }
  }

  // 8:00 AM of the day after this one where the phone is, in milliseconds since the Unix epoch.
  private func tomorrowMorning(after time: Int) -> Int {
    let now = Date(timeIntervalSince1970: Double(time) / 1000)
    guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
      let morning = calendar.date(bySettingHour: 8, minute: 0, second: 0, of: tomorrow)
    else { preconditionFailure("The calendar has no tomorrow") }
    return Int(morning.timeIntervalSince1970 * 1000)
  }

  // Whether a notification still calls for anything, or says what the person would want to know. A
  // task that the phone doesn't have yet does.
  func isCurrent(_ notification: NotificationContent, in db: Database) throws -> Bool {
    guard notification.category != .done, let person = try Self.person(db),
      let task = try RecordColumns.fetch(.task, id: notification.task, in: db)
    else { return true }
    return task.awaits(person.id)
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
        return Day(due.date(in: calendar), in: calendar) <= today
      }
  }
}

extension SyncRecord {
  // Whether the task is open and on this person's list, as far as the phone knows.
  fileprivate func awaits(_ person: UUID) -> Bool {
    !deleted && integer(.completedAt) == nil && (id(.list) ?? person) == person
  }
}
