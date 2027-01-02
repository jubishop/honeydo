import AppSync
import AppSyncServer
import Foundation
import HoneydoSync
import SQLiteNIO

// The time where a phone is, which says what is due today there.
struct PhoneZone: Sendable {
  let calendar: Calendar

  // Nil for a time zone the server doesn't know.
  init?(_ name: String) {
    guard let zone = TimeZone(identifier: name) else { return nil }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    self.calendar = calendar
  }

  // The date it is there, such as "2026-12-25".
  func day(at time: Int) -> String { Day(Date(milliseconds: time), in: calendar).text }

  // When the next day begins there.
  func midnight(after time: Int) -> Int {
    Day(Date(milliseconds: time), in: calendar).adding(days: 1).start(in: calendar).milliseconds
  }
}

// Where a person is, as the phone of theirs that registered last has it, which says when it is night there.
struct PersonZone: Sendable {
  let calendar: Calendar
  // When a phone first said so, in milliseconds since the Unix epoch.
  let since: Int
}

extension Migration {
  // Where each person is, even once no phone of theirs gets notifications.
  static let personZoneTable = Migration(
    """
    CREATE TABLE person_zones (
      person TEXT PRIMARY KEY NOT NULL,
      time_zone TEXT NOT NULL,
      since INTEGER NOT NULL
    ) WITHOUT ROWID
    """,
    """
    INSERT INTO person_zones (person, time_zone, since)
    SELECT person, max(time_zone), 0 FROM devices GROUP BY person
    """
  )
}

// A phone that gets its person's notifications.
struct Device: Sendable {
  let install: UUID
  let person: UUID
  let token: String
  let environment: PushEnvironment
  // The bundle ID of its app.
  let topic: String
  let zone: PhoneZone
  // What its icon shows, as far as the server knows: the last count the server sent it, or that it
  // worked out itself for an edit of its own.
  let badge: Int

  fileprivate init(_ row: SQLiteRow) throws {
    guard let install = row.column("install")?.string.flatMap(UUID.init(uuidString:)),
      let person = row.column("person")?.string.flatMap(UUID.init(uuidString:)),
      let token = row.column("token")?.string,
      let environment = row.column("environment")?.string.flatMap(PushEnvironment.init(rawValue:)),
      let topic = row.column("topic")?.string,
      let zone = row.column("time_zone")?.string.flatMap(PhoneZone.init),
      let badge = row.column("badge")?.integer
    else { throw NotificationError.unreadableRow }
    self.install = install
    self.person = person
    self.token = token
    self.environment = environment
    self.topic = topic
    self.zone = zone
    self.badge = badge
  }
}

// The routes by which a phone says where its notifications go, and that they no longer go there.
func deviceRoutes(on server: Server) -> [ServerRoute] {
  let path = "\(SyncAPI.Path.devices)/:install"
  @Sendable func install(_ request: ServerRequest) throws -> UUID {
    guard let id = request.parameter("install").flatMap(UUID.init(uuidString:)) else {
      throw APIError.badRequest("The install ID isn't a UUID.")
    }
    return id
  }
  return [
    ServerRoute(.put, path) { request in
      let install = try install(request)
      let registration = try await request.json(DeviceRegistration.self, limit: 4_096)
      guard let person = request.member else { throw APIError.badRequest("No one is named.") }
      try registration.check()
      try await server.write { transaction in
        try await transaction.register(
          install,
          of: person,
          registration,
          at: server.clock.milliseconds
        )
      }
      return .noContent
    },
    ServerRoute(.delete, path) { request in
      let install = try install(request)
      try await server.write { try await $0.dropDevice(install) }
      return .noContent
    },
  ]
}

extension DeviceRegistration {
  // The app's own bundle IDs: Honeydo's and Honeydo Dev's.
  private static let topics: Set<String> = [
    "com.artisanalsoftware.Honeydo", "com.artisanalsoftware.Honeydo.dev",
  ]

  fileprivate func check() throws {
    // Tokens are 32 bytes today, and Apple says that they can grow.
    guard (64...200).contains(token.utf8.count), token.utf8.count.isMultiple(of: 2),
      token.utf8.allSatisfy({
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0)
          || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains($0)
      })
    else { throw APIError.badRequest("The token isn't lowercase hexadecimal.") }
    guard Self.topics.contains(topic) else {
      throw APIError.badRequest("The topic isn't one of the app's bundle IDs.")
    }
    guard PhoneZone(timeZone) != nil else {
      throw APIError.badRequest("The time zone is unknown.")
    }
  }
}

extension Transaction {
  func devices() async throws -> [Device] {
    try await execute("SELECT * FROM devices").map(Device.init)
  }

  func device(_ install: UUID) async throws -> Device? {
    try await execute("SELECT * FROM devices WHERE install = ?", [.text(install.uuidString)]).first
      .map(Device.init)
  }

  // Sends a person's notifications to this install from now on, in place of wherever its token went
  // before. The app is open then and sets its own badge, so the server takes it to show the count.
  fileprivate func register(
    _ install: UUID,
    of person: UUID,
    _ registration: DeviceRegistration,
    at now: Int
  ) async throws {
    guard let zone = PhoneZone(registration.timeZone) else { return }
    if let last = try await device(install), last.person != person {
      try await dropDevice(install)
    }
    for row in try await execute(
      "SELECT install FROM devices WHERE token = ? AND install <> ?",
      [.text(registration.token), .text(install.uuidString)]
    ) {
      guard let other = row.column("install")?.string.flatMap(UUID.init(uuidString:)) else {
        throw NotificationError.unreadableRow
      }
      try await dropDevice(other)
    }
    try await execute(
      """
      REPLACE INTO devices (install, person, token, environment, topic, time_zone, badge)
      VALUES (?, ?, ?, ?, ?, ?, ?)
      """,
      [
        .text(install.uuidString), .text(person.uuidString), .text(registration.token),
        .text(registration.environment.rawValue), .text(registration.topic),
        .text(registration.timeZone), .integer(try await dueCount(of: person, in: zone, at: now)),
      ]
    )
    try await dropBadgePush(to: install)
    if try await place(person, in: registration.timeZone, at: now) {
      try await passZone(of: person, at: now)
    }
  }

  // Where a person is, or nil before any phone of theirs registers.
  func personZone(of person: UUID?) async throws -> PersonZone? {
    guard let person,
      let row = try await execute(
        "SELECT time_zone, since FROM person_zones WHERE person = ?",
        [.text(person.uuidString)]
      )
      .first
    else { return nil }
    guard let zone = row.column("time_zone")?.string.flatMap(PhoneZone.init),
      let since = row.column("since")?.integer
    else { throw NotificationError.unreadableRow }
    return PersonZone(calendar: zone.calendar, since: since)
  }

  // Records where a person is now, and returns whether that is news.
  private func place(_ person: UUID, in zone: String, at now: Int) async throws -> Bool {
    let isKnown =
      try await !execute(
        "SELECT 1 FROM person_zones WHERE person = ? AND time_zone = ?",
        [.text(person.uuidString), .text(zone)]
      )
      .isEmpty
    if isKnown { return false }
    try await execute(
      "REPLACE INTO person_zones (person, time_zone, since) VALUES (?, ?, ?)",
      [.text(person.uuidString), .text(zone), .integer(now)]
    )
    return true
  }

  // Forgets a phone, with whatever waits to go to it.
  func dropDevice(_ install: UUID) async throws {
    try await execute("DELETE FROM pushes WHERE install = ?", [.text(install.uuidString)])
    try await execute("DELETE FROM devices WHERE install = ?", [.text(install.uuidString)])
  }

  // How many open tasks on a person's list are due today or overdue where a phone is.
  func dueCount(of person: UUID, in zone: PhoneZone, at now: Int) async throws -> Int {
    let row =
      try await execute(
        """
        SELECT count(*) AS count FROM due_tasks WHERE person = ? AND CASE typeof(due)
          WHEN 'integer' THEN due < ? ELSE due <= ? END
        """,
        [.text(person.uuidString), .integer(zone.midnight(after: now)), .text(zone.day(at: now))]
      )
      .first
    guard let count = row?.column("count")?.integer else { throw NotificationError.unreadableRow }
    return count
  }

  // Records the new count for the phones that made an edit, since each works out its own badge.
  func recordBadges(on phones: Set<UUID>, at now: Int) async throws {
    for device in try await devices() where phones.contains(device.install) {
      let count = try await dueCount(of: device.person, in: device.zone, at: now)
      if count != device.badge { try await recordBadge(count, on: device.install) }
    }
  }

  // Queues a push for each phone whose icon no longer shows the right count, such as after midnight,
  // unless a notification that carries the count is about to go there.
  func queueBadges(at now: Int) async throws {
    for device in try await devices() {
      let count = try await dueCount(of: device.person, in: device.zone, at: now)
      if count == device.badge {
        try await dropBadgePush(to: device.install)
        continue
      }
      let install = SQLiteData.text(device.install.uuidString)
      let isCarried =
        try await !execute(
          """
          SELECT 1 FROM pushes WHERE install = ? AND (task IS NULL OR next_try <= ?) LIMIT 1
          """,
          [install, .integer(now)]
        )
        .isEmpty
      if isCarried { continue }
      try await execute(
        "INSERT INTO pushes (install, next_try, expires) VALUES (?, ?, ?)",
        [install, .integer(now), .integer(now + notificationLife)]
      )
    }
  }

  // Records what a phone's icon shows, which leaves no badge to push.
  func recordBadge(_ count: Int, on install: UUID) async throws {
    try await execute(
      "UPDATE devices SET badge = ? WHERE install = ?",
      [.integer(count), .text(install.uuidString)]
    )
    try await dropBadgePush(to: install)
  }

  private func dropBadgePush(to install: UUID) async throws {
    try await execute(
      "DELETE FROM pushes WHERE install = ? AND task IS NULL",
      [.text(install.uuidString)]
    )
  }
}
