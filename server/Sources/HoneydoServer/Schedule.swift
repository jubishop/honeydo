import AppSync
import AppSyncServer
import Foundation
import HoneydoSync
import SQLiteNIO

// What a notification tells, as the `notifications` table names it. A release can go back to the one before,
// which fails on a name it doesn't know.
enum NotificationKind: String, Sendable, CaseIterable {
  // The task is due.
  case due
  // It starts.
  case start
  // Another time that someone chose for it came, or its interval brought its last reminder back.
  case chosen
  // A snooze ended.
  case snoozed
  // The other person assigned it.
  case assigned
  // The person it was assigned to finished it, rather than whoever assigned it.
  case done

  // Whether it reminds someone of a task at one of its times. Each such one takes the place of the last.
  var isReminder: Bool {
    switch self {
    case .due, .start, .chosen, .snoozed: true
    case .assigned, .done: false
    }
  }

  // Those as a list in SQL.
  fileprivate static let reminders = allCases.filter(\.isReminder).map { "'\($0.rawValue)'" }
    .joined(separator: ", ")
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

  // When a repeating task's dates pass to a turn that nothing has written yet, or a reminder comes that an
  // interval repeats, so what the task calls for is worked out again.
  static let turnTable = Migration(
    """
    CREATE TABLE turns (
      task TEXT PRIMARY KEY NOT NULL,
      time INTEGER NOT NULL
    ) WITHOUT ROWID
    """
  )
}

extension SyncRecord {
  // Whether the server knows enough of a task to tell anyone of it, and nobody deleted it.
  fileprivate var isLive: Bool { !isDeleted && fields[.title] != nil && id(.list) != nil }

  fileprivate var isCompleted: Bool { integer(.completedAt) != nil }

  var isOpen: Bool { isLive && !isCompleted }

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

  // Brings up to date the tasks that the time alone has moved to another turn or repeat.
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

  // Brings up to date the tasks on a person's list that pause overnight, which is at another time once the
  // person is in another time zone.
  func passZone(of person: UUID, at now: Int) async throws {
    let restore = try await lastRestore()
    for task in try await records(.task)
    where task.id(.list) == person && task.remindInterval?.pauses == true {
      try await update(task, at: now, restore: restore)
    }
  }

  // When a task next passes to another turn or repeat, or nil when none does on its own.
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
    let (reminders, next) = task.reminders(
      since: restore,
      at: now,
      where: try await personZone(of: task.id(.list))
    )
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
  // person's. One that nothing could send within its day is dropped. Of a task's reminders, only the latest
  // goes, in place of any that still waits for another try.
  func queueNotifications(at now: Int) async throws {
    let old = SQLiteData.integer(now - notificationLife)
    try await execute("DELETE FROM notifications WHERE time <= ?", [old])
    try await execute("DELETE FROM pushes WHERE expires <= ?", [.integer(now)])
    let isReady = "sent = 0 AND time <= ? AND kind IN (\(NotificationKind.reminders))"
    try await execute(
      """
      UPDATE notifications SET sent = 1 WHERE \(isReady) AND time < (
        SELECT max(time) FROM notifications AS others
        WHERE others.task = notifications.task AND others.person = notifications.person AND \(isReady)
      )
      """,
      [.integer(now), .integer(now)]
    )
    try await execute(
      """
      DELETE FROM pushes WHERE kind IN (\(NotificationKind.reminders))
        AND task IN (SELECT task FROM notifications WHERE \(isReady))
      """,
      [.integer(now)]
    )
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
