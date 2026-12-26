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
  // The person it was assigned to finished it.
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
}

extension SyncRecord {
  // Whether the server knows enough of a task to tell anyone of it, and nobody deleted it.
  fileprivate var isLive: Bool { !deleted && fields[.title] != nil && id(.list) != nil }

  fileprivate var isCompleted: Bool { integer(.completedAt) != nil }

  fileprivate var isOpen: Bool { isLive && !isCompleted }

  // Whoever assigned the task to someone else, or nil.
  fileprivate var assigner: UUID? {
    guard let assigner = id(.assignedBy), assigner != id(.list) else { return nil }
    return assigner
  }

  // The times that the task calls for a reminder at, by the switches of its own. Each needs the
  // latest write it rests on to come before it, so a time set in the past, or a task put back after
  // its time, reminds nobody.
  fileprivate func reminders(since restore: Int) -> [Int: NotificationKind] {
    guard isOpen else { return [:] }
    var reminders: [Int: NotificationKind] = [:]
    func remind(_ kind: NotificationKind, at field: FieldName, resting fields: FieldName...) {
      guard let time = integer(field), time >= restore, reminders[time] == nil else { return }
      let latest = ([field, .list, .completedAt] + fields)
        .compactMap { self.fields[$0]?.clock.time }
      guard latest.allSatisfy({ $0 < time }) else { return }
      reminders[time] = kind
    }
    if bool(.notifyWhenDue) { remind(.due, at: .due, resting: .notifyWhenDue) }
    if bool(.notifyWhenStarts) { remind(.start, at: .start, resting: .notifyWhenStarts) }
    remind(.chosen, at: .notifyAt)
    remind(.snoozed, at: .snoozedUntil)
    return reminders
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
    let isAssignment = task.fields[.assignedBy]?.clock != before?.fields[.assignedBy]?.clock
    try await update(task, at: now, restore: restore, isAssignment: isAssignment)
    guard let person = task.id(.list), let assigner = task.assigner else { return }
    if task.isOpen, task.bool(.notifyNow), isNew(.assignedBy) {
      try await notify(person, .assigned, of: task, at: now)
    }
    if task.isLive, task.isCompleted, before?.isCompleted != true, task.bool(.notifyWhenDone),
      isNew(.completedAt)
    {
      try await notify(assigner, .done, of: task, at: now)
    }
  }

  // Brings every task's notifications up to date, as when the server starts, since a release from
  // before it had any may have run meanwhile.
  func scheduleAll(at now: Int) async throws {
    let restore = try await lastRestore()
    for task in try await records(.task) {
      try await update(task, at: now, restore: restore, isAssignment: false)
      try await countDue(task)
    }
  }

  // Drops what a task no longer calls for, and adds the reminders it now does.
  private func update(
    _ task: SyncRecord,
    at now: Int,
    restore: Int,
    isAssignment: Bool
  ) async throws {
    let id = SQLiteData.text(task.id.uuidString)
    let reminders = task.reminders(since: restore)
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
          reminders[time] == kind && person == task.id(.list)
        case .assigned:
          !isAssignment && task.isOpen && task.assigner != nil && task.bool(.notifyNow)
            && person == task.id(.list)
        case .done:
          !isAssignment && task.isLive && task.isCompleted && task.bool(.notifyWhenDone)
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
    for (time, kind) in reminders where !known.contains(time) && time + notificationLife > now {
      try await add(kind, of: task, at: time, to: person)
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
  // sent, and drops every phone, any of which may have changed hands since.
  func restored(at time: Int) async throws {
    try await execute("DELETE FROM pushes")
    try await execute("DELETE FROM devices")
    try await execute("DELETE FROM notifications WHERE sent = 0 AND time < ?", [.integer(time)])
    try await execute("REPLACE INTO restores (singleton, time) VALUES (1, ?)", [.integer(time)])
  }

  // When a backup was last restored, before which nothing is told, or 0.
  private func lastRestore() async throws -> Int {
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

  // Keeps what the badges count of a task: an open one with a due date.
  func countDue(_ task: SyncRecord) async throws {
    let due: SQLiteData? =
      switch task.value(.due) {
      case .integer(let time): .integer(time)
      case .string(let day): .text(day)
      default: nil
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
