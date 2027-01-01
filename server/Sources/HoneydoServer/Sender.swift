import AppSync
import AppSyncServer
import Foundation
import HoneydoSync
import SQLiteNIO

// Sends each notification when its time comes, and each badge when its count changes. What waits is
// in the database, so a restart loses nothing.
struct Sender: Sendable {
  // The most pushes on their way at once.
  private static let batch = 50

  let server: Server
  // What the two people are called, by ID.
  let names: [UUID: String]
  // Nil without Apple's settings, when nothing goes, and what would have waits a day and is dropped.
  let apns: APNs?

  func run() async throws {
    // From before the first look, so nothing that changes meanwhile goes unnoticed.
    let commits = server.commits()
    var isScheduled = false
    while true {
      var wait: Duration?
      do {
        if !isScheduled {
          try await server.write { try await $0.scheduleAll(at: server.clock.milliseconds) }
          isScheduled = true
        }
        wait = try await sendReady()
      } catch {
        try Task.checkCancellation()
        server.reporter.report("notifications failed", error: error)
        wait = .seconds(60)
      }
      try await commits.next(within: wait)
    }
  }

  // Sends what is ready to go, and returns how long until something else may be, or nil when only a
  // commit can bring it.
  private func sendReady() async throws -> Duration? {
    let now = server.clock.milliseconds
    let (ready, next) = try await server.write { transaction in
      try await transaction.passTurns(at: now)
      try await transaction.queueNotifications(at: now)
      try await transaction.queueBadges(at: now)
      var next = [try await transaction.nextNotification(), try await transaction.nextTurn()]
      next += try await transaction.devices().map { $0.zone.midnight(after: now) }
      guard apns != nil else { return ([Delivery](), next.compactMap(\.self).min()) }
      next.append(try await transaction.nextTry(after: now))
      return (try await deliveries(in: transaction, at: now), next.compactMap(\.self).min())
    }
    guard let apns, !ready.isEmpty else {
      return next.map { .milliseconds(max(0, $0 - server.clock.milliseconds)) }
    }
    // Tasks of their own, so that when the server stops, a push on its way ends and is recorded,
    // rather than go again after the restart.
    let sends = ready.map { delivery in
      Task { try await finish(delivery, await apns.send(delivery.push)) }
    }
    var failure: (any Error)?
    for send in sends {
      do {
        try await send.value
      } catch {
        failure = error
      }
    }
    if let failure { throw failure }
    return .zero
  }

  // A push that is ready to go.
  private struct Delivery: Sendable {
    // Its row's ID.
    let id: Int
    let install: UUID
    // What it is about, or nil for the badge alone.
    let kind: NotificationKind?
    // How many times it has been tried.
    let tries: Int
    // The count it carries.
    let badge: Int
    let push: Push
  }

  private func deliveries(in transaction: Transaction, at now: Int) async throws -> [Delivery] {
    var deliveries: [Delivery] = []
    for row in try await transaction.execute(
      "SELECT * FROM pushes WHERE next_try <= ? ORDER BY next_try, id LIMIT ?",
      [.integer(now), .integer(Self.batch)]
    ) {
      guard let id = row.column("id")?.integer,
        let install = row.column("install")?.string.flatMap(UUID.init(uuidString:)),
        let device = try await transaction.device(install),
        let tries = row.column("tries")?.integer, let expires = row.column("expires")?.integer
      else { throw NotificationError.unreadableRow }
      let badge = try await transaction.dueCount(of: device.person, in: device.zone, at: now)
      var (payload, kind) = (Payload(badge: badge), nil as NotificationKind?)
      var (priority, collapseID) = (5, "badge")
      if let task = row.column("task")?.string, let time = row.column("time")?.integer {
        kind = row.column("kind")?.string.flatMap(NotificationKind.init(rawValue:))
        guard let kind,
          let record = try await transaction.record(.task, UUID(uuidString: task) ?? UUID())
        else { throw NotificationError.unreadableRow }
        let zone = try await transaction.personZone(of: record.id(.list))
        let reminder = record.reminder(of: kind, at: time, now: now, where: zone)
        let isOverdue =
          reminder.due?.isOverdue(at: Date(milliseconds: now), in: device.zone.calendar) ?? false
        payload.tell(kind, of: record, names: names, late: now - time, isOverdue: isOverdue)
        payload.turn = reminder.turn.map { PushTurn(day: $0, written: record.dateWritten) }
        // A task's latest reminder takes the place of the one before, and another try, its own.
        (priority, collapseID) = (10, kind.isReminder ? task : "\(task):\(time)")
      }
      deliveries.append(
        Delivery(
          id: id,
          install: install,
          kind: kind,
          tries: tries,
          badge: badge,
          push: Push(
            token: device.token,
            environment: device.environment,
            topic: device.topic,
            payload: try payload.encoded(),
            priority: priority,
            expires: expires,
            collapseID: collapseID
          )
        )
      )
    }
    return deliveries
  }

  // Records what came of a push.
  private func finish(_ delivery: Delivery, _ outcome: PushOutcome) async throws {
    let tries = delivery.tries + 1
    switch outcome {
    case .sent, .unregistered: break
    case .rejected(let failure): report(failure, of: delivery, isFinal: true)
    // One that gets through on a later try, as after a dropped connection, is no problem yet.
    case .retry(let failure): if tries >= 3 { report(failure, of: delivery, isFinal: false) }
    }
    try await server.write { transaction in
      switch outcome {
      case .sent:
        try await transaction.dropPush(delivery.id)
        try await transaction.recordBadge(delivery.badge, on: delivery.install)
      case .rejected:
        try await transaction.dropPush(delivery.id)
        // Another try would be refused too, so the next count goes instead.
        if delivery.kind == nil {
          try await transaction.recordBadge(delivery.badge, on: delivery.install)
        }
      case .unregistered:
        // A phone that has registered another token since gets the push there.
        guard try await transaction.device(delivery.install)?.token == delivery.push.token else {
          return
        }
        try await transaction.dropDevice(delivery.install)
      case .retry:
        let wait = min(60, 1 << min(tries, 6))
        try await transaction.execute(
          "UPDATE pushes SET tries = ?, next_try = ? WHERE id = ?",
          [
            .integer(tries), .integer(server.clock.milliseconds + wait * 1000),
            .integer(delivery.id),
          ]
        )
      }
    }
  }

  private func report(_ failure: PushFailure, of delivery: Delivery, isFinal: Bool) {
    var fields = [
      "kind": delivery.kind?.rawValue ?? "badge",
      "environment": delivery.push.environment.rawValue,
      "final": String(isFinal),
    ]
    fields["status"] = failure.status.map(String.init)
    fields["reason"] = failure.reason
    server.reporter.report("push delivery failed", fields: fields, error: failure.error)
  }
}

extension Transaction {
  fileprivate func dropPush(_ id: Int) async throws {
    try await execute("DELETE FROM pushes WHERE id = ?", [.integer(id)])
  }

  // When the next push that isn't ready yet is to be tried, or nil when none waits.
  fileprivate func nextTry(after now: Int) async throws -> Int? {
    try await execute(
      "SELECT min(next_try) AS time FROM pushes WHERE next_try > ?",
      [.integer(now)]
    )
    .first?
    .column("time")?
    .integer
  }
}

// What a push holds.
private struct Payload: Encodable {
  private struct APS: Encodable {
    struct Alert: Encodable {
      var title: String
      var body: String
    }

    var alert: Alert?
    var badge: Int
    var sound: String?
    var category: PushCategory?
  }

  private enum CodingKeys: String, CodingKey {
    case aps
    case taskID
    case turn
    case written
  }

  // The most that Apple takes.
  private static let limit = 4_096
  // How late a reminder of a due or start time says that it has passed, in milliseconds.
  private static let passed = 10 * 60_000

  private var aps: APS
  private var taskID: String?
  // For a repeating task, the turn it is about.
  var turn: PushTurn?
  // Which text holds the task's title.
  private var titleField: WritableKeyPath<APS.Alert, String> = \.title

  init(badge: Int) {
    aps = APS(badge: badge)
  }

  // Tells of a task, this many milliseconds after the notification's time. `isOverdue` says whether the turn
  // it is about is.
  mutating func tell(
    _ kind: NotificationKind,
    of task: SyncRecord,
    names: [UUID: String],
    late: Int,
    isOverdue: Bool
  ) {
    func name(_ field: FieldName) -> String { task.id(field).flatMap { names[$0] } ?? "" }
    let title = task.string(.title)
    let what = task.isProject ? "project" : "task"
    let alert: APS.Alert
    switch kind {
    case .due:
      alert = .init(title: title, body: late > Self.passed ? "Overdue" : "Due now")
      aps.category = .reminder
    case .start:
      alert = .init(title: title, body: late > Self.passed ? "Started" : "Starts now")
      aps.category = .reminder
    case .chosen:
      alert = .init(title: title, body: isOverdue ? "Overdue" : "Reminder")
      aps.category = .reminder
    case .snoozed:
      alert = .init(title: title, body: "Reminder")
      aps.category = .reminder
    case .assigned:
      alert = .init(title: "\(name(.assignedBy)) assigned you a \(what)", body: title)
      aps.category = .assigned
      titleField = \.body
    case .done:
      alert = .init(title: "\(name(.list)) finished a \(what)", body: title)
      aps.category = .done
      titleField = \.body
    }
    aps.alert = alert
    aps.sound = "default"
    taskID = task.id.uuidString
  }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(aps, forKey: .aps)
    try container.encodeIfPresent(taskID, forKey: .taskID)
    try container.encodeIfPresent(turn?.day.text, forKey: .turn)
    try container.encodeIfPresent(turn?.written, forKey: .written)
  }

  // Its JSON, with the task's title cut short when that is what makes it too long. 200 characters
  // can each take many bytes.
  func encoded() throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    var payload = self
    var data = try encoder.encode(payload)
    guard var title = aps.alert?[keyPath: titleField] else { return data }
    while data.count > Self.limit, !title.isEmpty {
      title.removeLast()
      payload.aps.alert?[keyPath: titleField] = title + "\u{2026}"
      data = try encoder.encode(payload)
    }
    return data
  }
}
