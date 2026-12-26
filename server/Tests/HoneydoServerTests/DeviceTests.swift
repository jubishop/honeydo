import AppSync
import FakeAPNs
import Foundation
import HTTPTypes
import HoneydoServer
import HoneydoSync
import Testing

// Which phones get whose notifications.
@Suite(.timeLimit(.minutes(1)))
struct DeviceTests {
  @Test func eachPhoneOfAPersonIsNotifiedOnce() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        // Opening the app again sends the same token.
        try await run.register()
        let second = Phone(run.ann.client, .second)
        #expect(try await second.register().status == .noContent)
        try await run.ann.assign(
          UUID(),
          "Pick up the cake",
          to: .second,
          at: noon,
          [.notifyNow: .bool(true)]
        )
        let tokens = try await run.pushes().map(\.token)
        #expect(Set(tokens) == [run.ben.token, second.token])
        #expect(tokens.count == 2)
      }
    }
  }

  @Test func aPhoneThatNeverRegisteredIsNotToldLater() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.ann.assign(
          UUID(),
          "Pick up the cake",
          to: .second,
          at: noon,
          [.notifyNow: .bool(true)]
        )
        try await run.expectSent([])
        try await run.register()
        try await run.expectSent([])
      }
    }
  }

  @Test func aNewTokenReplacesTheLast() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        var registration = run.ben.registration
        registration.token = String(repeating: "ab", count: 32)
        #expect(try await run.ben.register(registration).status == .noContent)
        try await run.ann.assign(
          UUID(),
          "Pick up the cake",
          to: .second,
          at: noon,
          [.notifyNow: .bool(true)]
        )
        #expect(try await run.pushes().map(\.token) == [registration.token])
      }
    }
  }

  // A phone set up from another's backup has an ID of its own, and Apple may give it that token.
  @Test func aTokenReachesOnlyItsLastInstall() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let restored = Phone(run.ann.client, .second)
        #expect(try await restored.register(run.ben.registration).status == .noContent)
        try await run.ann.assign(
          UUID(),
          "Pick up the cake",
          to: .second,
          at: noon,
          [.notifyNow: .bool(true)]
        )
        try await run.expectSent(["Ben: Ann assigned you a task / Pick up the cake (0)"])
      }
    }
  }

  @Test func aPhoneThatChangesHandsGetsOnlyItsNewPersonsNotifications() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let due: [FieldName: FieldValue] = [
          .due: .integer(noon + hour), .notifyWhenDue: .bool(true),
        ]
        try await run.ann.add(UUID(), "Ann's", at: noon, due)
        try await run.ben.add(UUID(), "Ben's", at: noon, due)
        // Ann's phone now says that it's Ben's.
        let phone = Phone(run.ann.client, .second, id: run.ann.id)
        #expect(try await phone.register().status == .noContent)
        run.advance(by: hour)
        try await run.expectSent(["Ann: Ben's / Due now (1)", "Ben: Ben's / Due now (1)"])
      }
    }
  }

  @Test func aPhoneWithNotificationsOffGetsNone() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        #expect(try await run.ben.unregister().status == .noContent)
        #expect(try await run.ben.unregister().status == .noContent)
        try await run.ann.assign(
          UUID(),
          "Pick up the cake",
          to: .second,
          at: noon,
          [.notifyNow: .bool(true), .due: .string("2026-12-25")]
        )
        try await run.expectSent([])
      }
    }
  }

  @Test func aRegistrationMustMakeSense() async throws {
    try await withServer { client in
      let phone = Phone(client, .owner)
      let changes: [(inout DeviceRegistration) -> Void] = [
        { $0.token = "abc" }, { $0.token = "../" + $0.token.dropFirst(3) },
        { $0.topic = "com.example.Other" }, { $0.timeZone = "Mars/Olympus" },
      ]
      for change in changes {
        var registration = phone.registration
        change(&registration)
        let answer = try await phone.register(registration)
        #expect(answer.status == .badRequest, "\(registration)")
      }
      let dropped = try await phone.send(.delete, "\(SyncAPI.Path.devices)/mine")
      #expect(dropped.status == .badRequest)
    }
  }
}
