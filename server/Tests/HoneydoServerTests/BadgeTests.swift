import AppSync
import FakeAPNs
import Foundation
import HTTPTypes
import HoneydoServer
import HoneydoSync
import Testing

// The count on each person's icon: the open tasks on their list that are due today or overdue.
@Suite(.timeLimit(.minutes(1)))
struct BadgeTests {
  private static let today = FieldValue.string("2026-12-25")

  @Test func itChangesWhenTheDayDoes() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        for due in [
          "2026-12-25", "2026-12-26", "2026-12-26", "2026-12-28",
        ] {
          try await run.ann.add(UUID(), "Due \(due)", at: noon, [.due: .string(due)])
        }
        // At 8:00 AM the day after, with no notification.
        try await run.ann.add(UUID(), "Early", at: noon, [.due: .integer(noon + 20 * hour)])
        run.clock.advance(to: noon + 12 * hour - 1)
        try await run.expectSent([])
        run.clock.advance(to: noon + 12 * hour)
        try await run.expectSent(["Ann: (4)"])
        run.advance(by: day)
        try await run.expectSent([])
        run.advance(by: day)
        try await run.expectSent(["Ann: (5)"])
      }
    }
  }

  // Midnight comes to a phone where it is.
  @Test func itFollowsThePhonesTimeZone() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        var registration = run.ann.registration
        registration.timeZone = "America/New_York"
        #expect(try await run.ann.register(registration).status == .noContent)
        let tomorrow: [FieldName: FieldValue] = [.due: .string("2026-12-26")]
        try await run.ann.add(UUID(), "Ann's", at: noon, tomorrow)
        try await run.ben.add(UUID(), "Ben's", at: noon, tomorrow)
        run.advance(by: 9 * hour)
        try await run.expectSent(["Ann: (1)"])
        run.advance(by: 3 * hour)
        try await run.expectSent(["Ben: (1)"])
      }
    }
  }

  @Test func itChangesWhenTheOtherPersonAssignsOrWithdraws() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.assign(task, "Pick up", to: .second, at: noon, [.due: Self.today])
        try await run.expectSent(["Ben: (1)"])
        try await run.ann.edit(task, at: noon + 1, [.title: .string("Pick up the cake")])
        try await run.expectSent([])
        try await run.ann.edit(task, at: noon + 2, [.due: .string("2026-12-31")])
        try await run.expectSent(["Ben: (0)"])
        try await run.ann.edit(task, at: noon + 3, [.due: Self.today])
        try await run.expectSent(["Ben: (1)"])
        try await run.ann.edit(task, at: noon + 4, [.deleted: .bool(true)])
        try await run.expectSent(["Ben: (0)"])
      }
    }
  }

  // The phone that made an edit works out its own badge, and the person's others hear from here.
  @Test func anEditPushesNoBadgeToItsOwnPhone() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let second = Phone(run.ann.client, .owner)
        #expect(try await second.register().status == .noContent)
        let task = UUID()
        // Private tasks count too.
        try await run.ann.add(
          task,
          "Surprise",
          at: noon,
          [
            .due: Self.today, .markedPrivate: .bool(true),
          ]
        )
        let added = try await run.pushes()
        #expect(added.map(\.token) == [second.token])
        #expect(added.map(\.badge) == [1])
        try await second.complete(task, at: noon + 1)
        try await run.expectSent(["Ann: (0)"])
      }
    }
  }

  // A count that comes back before its push went leaves nothing to push.
  @Test func aCountThatComesBackIsNotPushed() async throws {
    try await NotifiedHousehold.with { household in
      let task = UUID()
      try await household.session { run in
        try await run.register()
        run.apns.answer { _ in .status(503) }
        try await run.ann.assign(task, "Pick up", to: .second, at: noon, [.due: Self.today])
        _ = await run.apns.first { $0.token == run.ben.token }
        try await run.ann.edit(task, at: noon + 1, [.deleted: .bool(true)])
        run.apns.answer { _ in .status(200) }
        run.advance(by: minute)
        // Only the one that Apple refused.
        try await run.expectSent(["Ben: (1)"])
      }
    }
  }
}
