import AppSync
import Crypto
import FakeAPNs
import Foundation
import HTTPTypes
import HoneydoServer
import HoneydoSync
import Testing

// How the server reaches Apple, and what it does when it can't.
@Suite(.timeLimit(.minutes(5)))
struct SenderTests {
  private static let due: [FieldName: FieldValue] = [
    .due: .integer(noon + hour), .notifyWhenDue: .bool(true),
  ]

  @Test func aNotificationSaysAllThatAppleAndTheAppNeed() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.add(task, "Call the plumber", at: noon, Self.due)
        run.advance(by: hour)
        let pushes = try await run.pushes()
        #expect(pushes.count == 1)
        let push = try #require(pushes.first)
        #expect(push.host == .production)
        #expect(push.token == run.ann.token)
        #expect(
          push.payload == """
            {"aps":{"alert":{"body":"Due now","title":"Call the plumber"},"badge":1,\
            "category":"REMINDER","sound":"default"},"taskID":"\(task.uuidString)"}
            """
        )
        #expect(push.headers["apns-topic"] == Phone.topic)
        #expect(push.headers["apns-push-type"] == "alert")
        #expect(push.headers["apns-priority"] == "10")
        #expect(push.headers["apns-collapse-id"] == task.uuidString)
        #expect(push.headers["apns-expiration"] == String((noon + hour + day) / 1000))

        // Signed by the server's key, as itself, now.
        let token = try #require(push.headers["authorization"]?.wholeMatch(of: /bearer (.+)/)?.1)
        let parts = token.split(separator: ".")
        try #require(parts.count == 3)
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: decoded(parts[2]))
        let signed = Data("\(parts[0]).\(parts[1])".utf8)
        #expect(run.apns.publicKey.isValidSignature(signature, for: signed))
        #expect(
          try String(bytes: decoded(parts[0]), encoding: .utf8)
            == #"{"alg":"ES256","kid":"KEY1234567"}"#
        )
        #expect(
          try String(bytes: decoded(parts[1]), encoding: .utf8)
            == #"{"iat":\#((noon + hour) / 1000),"iss":"TEAM123456"}"#
        )
      }
    }
  }

  @Test func aBadgeAloneSaysOnlyThat() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        var registration = run.ben.registration
        registration.environment = .sandbox
        registration.topic = "com.artisanalsoftware.Honeydo.dev"
        #expect(try await run.ben.register(registration).status == .noContent)
        try await run.ann.assign(
          UUID(),
          "Pick up the cake",
          to: .second,
          at: noon,
          [.due: .string("2026-12-25")]
        )
        let pushes = try await run.pushes()
        #expect(pushes.count == 1)
        let push = try #require(pushes.first)
        #expect(push.host == .sandbox)
        #expect(push.payload == #"{"aps":{"badge":1}}"#)
        #expect(push.headers["apns-topic"] == registration.topic)
        #expect(push.headers["apns-priority"] == "5")
        #expect(push.headers["apns-collapse-id"] == "badge")
      }
    }
  }

  // The longest title is 200 characters, each of which can take many bytes.
  @Test func aTitleThatTakesTooMuchRoomIsCut() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let title = String(
          repeating: "\u{1F469}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}\u{1F466}",
          count: 200
        )
        try await run.ann.add(UUID(), title, at: noon, Self.due)
        run.advance(by: hour)
        let push = try #require(try await run.pushes().first)
        #expect((4_050...4_096).contains(push.payload.utf8.count))
        let sent = try #require(push.title)
        #expect(sent.last == "\u{2026}")
        #expect(title.hasPrefix(sent.dropLast()))
      }
    }
  }

  // With nothing else to wake the server.
  @Test func aNotificationGoesWhenItsTimeComes() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        try await run.ann.add(UUID(), "Call the plumber", at: noon, Self.due)
        await run.clock.sleeps(for: .seconds(3600))
        run.advance(by: hour)
        let push = await run.apns.first { $0.title != nil }
        #expect(push?.title == "Call the plumber")
      }
    }
  }

  @Test func aPushThatFailsIsTriedAgain() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        try await run.ann.add(UUID(), "Call the plumber", at: noon, Self.due)
        run.apns.answer { $0.title == "Call the plumber" ? .status(503) : .status(200) }
        run.advance(by: hour)
        let expected = "Ann: Call the plumber / Due now (1)"
        try await run.expectSent([expected])
        run.advance(by: 1_999)
        try await run.expectSent([])
        run.advance(by: 1)
        try await run.expectSent([expected])
        run.advance(by: 3_999)
        try await run.expectSent([])
        run.apns.answer { _ in .status(200) }
        run.advance(by: 1)
        try await run.expectSent([expected])
        run.advance(by: hour)
        try await run.expectSent([])
      }
    }
  }

  // The connection may be dead, so the next try takes another.
  @Test func aPushThatGetsNoAnswerIsTriedAgain() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        try await run.ann.add(UUID(), "Call the plumber", at: noon, Self.due)
        run.apns.answer { _ in .never }
        await run.clock.sleeps(for: .seconds(3600))
        run.advance(by: hour)
        _ = await run.apns.first { $0.title == "Call the plumber" }
        run.apns.answer { _ in .status(200) }
        await run.clock.sleeps(for: .seconds(10))
        run.advance(by: 10_000)
        await run.clock.sleeps(for: .seconds(2))
        run.advance(by: 2_000)
        let expected = "Ann: Call the plumber / Due now (1)"
        try await run.expectSent([expected, expected])
      }
    }
  }

  // For a day after the notification's time.
  @Test func aPushThatNeverGetsThroughIsDropped() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        try await run.ann.add(UUID(), "Call the plumber", at: noon, Self.due)
        run.apns.answer { $0.title == nil ? .status(200) : .status(503) }
        await run.clock.sleeps(for: .seconds(3600))
        run.advance(by: hour)
        _ = await run.apns.first { $0.title == "Call the plumber" }
        await run.clock.sleeps(for: .seconds(2))
        run.advance(by: day)
        run.apns.answer { _ in .status(200) }
        try await run.expectSent(["Ann: Call the plumber / Due now (1)"])
      }
    }
  }

  @Test func aPushThatAppleRefusesIsDroppedAndReported() async throws {
    let reports = Reports()
    try await NotifiedHousehold.with { household in
      try await household.session(reports: reports) { run in
        try await run.register()
        try await run.ann.add(UUID(), "Call the plumber", at: noon, Self.due)
        run.apns.answer {
          $0.title == "Call the plumber"
            ? .status(403, reason: "InvalidProviderToken")
            : .status(200)
        }
        run.advance(by: hour)
        try await run.expectSent(["Ann: Call the plumber / Due now (1)"])
        run.advance(by: hour)
        try await run.expectSent([])
        let sent = await reports.text
        #expect(sent.contains("push delivery failed"))
        #expect(sent.contains("InvalidProviderToken"))
        #expect(!sent.contains(run.ann.token))
        #expect(!sent.contains("plumber"))
      }
    }
  }

  @Test(
    arguments: [(410, "Unregistered"), (400, "BadDeviceToken"), (400, "DeviceTokenNotForTopic")]
  )
  func aStaleTokenIsForgotten(_ status: Int, _ reason: String) async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        for title in ["Call the plumber", "Call the florist"] {
          try await run.ann.add(UUID(), title, at: noon, Self.due)
        }
        try await run.ann.add(
          UUID(),
          "Renew passport",
          at: noon,
          [.notifyAt: .integer(noon + 2 * hour)]
        )
        let token = run.ann.token
        run.apns.answer { $0.token == token ? .status(status, reason: reason) : .status(200) }
        run.advance(by: hour)
        #expect(try await run.pushes().allSatisfy { $0.token == token })
        run.advance(by: hour)
        try await run.expectSent([])

        // Until the app registers again.
        run.apns.answer { _ in .status(200) }
        #expect(try await run.ann.register().status == .noContent)
        try await run.ann.add(
          UUID(),
          "Water plants",
          at: run.clock.time,
          [.notifyAt: .integer(run.clock.time + hour)]
        )
        run.advance(by: hour)
        try await run.expectSent(["Ann: Water plants / Reminder (2)"])
      }
    }
  }

  @Test func anExpiredSignatureIsReplaced() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        try await run.expectSent([])
        try await run.ann.add(
          UUID(),
          "Call the plumber",
          at: noon,
          [
            .notifyAt: .integer(noon + 25 * minute)
          ]
        )
        let first = try #require(run.apns.received.last?.headers["authorization"])
        run.apns.answer {
          $0.headers["authorization"] == first
            ? .status(403, reason: "ExpiredProviderToken") : .status(200)
        }
        await run.clock.sleeps(for: .seconds(25 * 60))
        run.advance(by: 25 * minute)
        await run.clock.sleeps(for: .seconds(2))
        run.advance(by: 2_000)
        // It goes to both of Ann's phones, and the first refusal replaces the signature for both.
        let latest = try await run.pushes().last
        #expect(latest.map { $0.headers["authorization"] != first } == true)
        let refused = run.apns.received.first { $0.title == "Call the plumber" }
        #expect(refused?.headers["authorization"] == first)
      }
    }
  }

  // Of one task's reminders, only the latest goes, since each takes the place of the one before.
  @Test func aServerThatWasDownCatchesUpOnTheLastDay() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        try await run.ann.add(UUID(), "Call the plumber", at: noon, Self.due)
        try await run.ann.add(
          UUID(),
          "Renew passport",
          at: noon,
          [
            .start: .integer(noon + hour + 30 * minute), .notifyWhenStarts: .bool(true),
            .due: .integer(noon + 2 * hour), .notifyWhenDue: .bool(true),
          ]
        )
        try await run.expectSent([])
      }
      household.clock.advance(to: noon + day + hour)
      try await household.session { run in
        try await run.expectSent(["Ann: Renew passport / Overdue (2)"])
      }
    }
  }

  @Test func aRestartRepeatsNothingAndLosesNothing() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        try await run.ann.add(UUID(), "Call the plumber", at: noon, Self.due)
        try await run.ann.add(UUID(), "Call the florist", at: noon, Self.due)
        run.apns.answer { $0.title == "Call the florist" ? .status(503) : .status(200) }
        run.advance(by: hour)
        try await run.expectSent([
          "Ann: Call the florist / Due now (2)", "Ann: Call the plumber / Due now (2)",
        ])
      }
      household.apns.answer { _ in .status(200) }
      household.clock.advance(to: noon + 2 * hour)
      try await household.session { run in
        try await run.expectSent(["Ann: Call the florist / Overdue (2)"])
      }
    }
  }

  // The settings can come later, as they do in production.
  @Test func withoutAKeyTheServerRunsAndSendsNothing() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session(hasKey: false) { run in
        try await run.register()
        try await run.ann.add(UUID(), "Call the plumber", at: noon, Self.due)
        run.advance(by: hour)
        // Until midnight, once it has looked again.
        await run.clock.sleeps(for: .seconds(11 * 3600))
        #expect(run.apns.received.isEmpty)
      }
      household.clock.advance(to: noon + 2 * hour)
      try await household.session { run in
        try await run.expectSent(["Ann: Call the plumber / Overdue (1)"])
      }
    }
  }

  private func decoded(_ part: Substring) throws -> Data {
    let text = part.replacing("-", with: "+").replacing("_", with: "/")
    let padding = String(repeating: "=", count: (4 - text.count % 4) % 4)
    return try #require(Data(base64Encoded: text + padding))
  }
}
