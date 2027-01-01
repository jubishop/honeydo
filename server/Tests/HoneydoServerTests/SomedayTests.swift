import AppSync
import AppSyncServer
import Foundation
import HoneydoServer
import HoneydoSync
import Testing

// What the server tells of tasks in Someday, which have no dates to remind anyone of.
@Suite(.timeLimit(.minutes(5)))
struct SomedayTests {
  // What putting a task into Someday writes.
  private static let someday: [FieldName: FieldValue] = [
    .someday: .bool(true), .start: .null, .due: .null, .notifyAt: .null, .repeats: .null,
  ]

  @Test func aTaskThatGoesInRemindsNobodyAndLeavesTheBadge() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.assign(
          task,
          "Hang the shelves",
          to: .second,
          at: noon,
          [
            .start: .integer(noon + hour), .notifyWhenStarts: .bool(true),
            .due: .integer(noon + 2 * hour), .notifyWhenDue: .bool(true),
            .notifyAt: .integer(noon + 3 * hour),
          ]
        )
        try await run.expectSent(["Ben: (1)"])
        try await run.ann.edit(task, at: noon + 1, Self.someday)
        try await run.expectSent(["Ben: (0)"])
        run.advance(by: day)
        try await run.expectSent([])
      }
    }
  }

  @Test func assigningOneAndCompletingItStillNotify() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        let switches: [FieldName: FieldValue] = [
          .notifyNow: .bool(true), .notifyWhenDone: .bool(true),
        ]
        try await run.ann.assign(
          task,
          "Build a treehouse",
          to: .second,
          at: noon,
          Self.someday.merging(switches) { $1 }
        )
        try await run.expectSent(["Ben: Ann assigned you a task / Build a treehouse (0)"])
        run.advance(by: day)
        try await run.expectSent([])
        try await run.ben.complete(task, at: run.clock.time)
        try await run.expectSent(["Ann: Ben finished a task / Build a treehouse (0)"])
      }
    }
  }
}
