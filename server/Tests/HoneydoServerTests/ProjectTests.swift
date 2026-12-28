import AppSync
import FakeAPNs
import Foundation
import HoneydoServer
import HoneydoSync
import Testing

// What a project and the tasks in it notify of, and what the badges count of them.
@Suite(.timeLimit(.minutes(1)))
struct ProjectTests {
  private static let project: [FieldName: FieldValue] = [.isProject: .bool(true)]

  // Whatever dates it still holds, as when one person sets them while the other moves it there.
  @Test func aTaskInAProjectNotifiesOfNoTime() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let (garden, dig) = (UUID(), UUID())
        try await run.ann.add(garden, "Garden", at: noon, Self.project)
        let dates: [FieldName: FieldValue] = [
          .due: .integer(noon + hour), .notifyWhenDue: .bool(true),
          .start: .integer(noon + minute), .notifyWhenStarts: .bool(true),
          .notifyAt: .integer(noon + 2 * hour), .snoozedUntil: .integer(noon + 3 * hour),
        ]
        try await run.ann.add(dig, "Dig", at: noon, dates)
        try await run.ann.edit(dig, at: noon + 1, [.project: .id(garden)])
        run.advance(by: 4 * hour)
        try await run.expectSent([])
        // Back on the list, it has what the form then says.
        try await run.ann.edit(
          dig,
          at: noon + 4 * hour,
          [
            .project: .null, .due: .null, .start: .null, .snoozedUntil: .null,
            .notifyAt: .integer(noon + 5 * hour),
          ]
        )
        run.advance(by: hour)
        try await run.expectSent(["Ann: Dig / Reminder (0)"])
      }
    }
  }

  // The badge counts the project once, by its own date.
  @Test func onlyTheProjectIsDue() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let garden = UUID()
        let today: [FieldName: FieldValue] = [.due: .string("2026-12-25")]
        try await run.ann.assign(
          garden,
          "Garden",
          to: .second,
          at: noon,
          today.merging(Self.project) { $1 }
        )
        for title in ["Dig", "Weed"] {
          let task: [FieldName: FieldValue] = [.project: .id(garden)]
          try await run.ann.assign(
            UUID(),
            title,
            to: .second,
            at: noon,
            today.merging(task) { $1 }
          )
        }
        try await run.expectSent(["Ben: (1)"])
        try await run.ann.complete(garden, at: noon + 1)
        try await run.expectSent(["Ben: (0)"])
      }
    }
  }

  // Each says which it is, and moving the project says nothing of its tasks.
  @Test func assigningAndFinishingAProjectSaysSo() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let (garden, dig) = (UUID(), UUID())
        try await run.ann.assign(
          garden,
          "Garden",
          to: .second,
          at: noon,
          Self.project.merging([.notifyNow: .bool(true), .notifyWhenDone: .bool(true)]) { $1 }
        )
        try await run.ann.assign(dig, "Dig", to: .second, at: noon, [.project: .id(garden)])
        let assigned = try await run.pushes()
        #expect(assigned.map(\.title) == ["Ann assigned you a project"])
        #expect(assigned.map(\.body) == ["Garden"])
        try await run.ben.complete(dig, at: noon + 1)
        try await run.ben.complete(garden, at: noon + 2)
        let done = try await run.pushes()
        #expect(done.map(\.title) == ["Ben finished a project"])
        #expect(done.map(\.body) == ["Garden"])
      }
    }
  }

  // The turn that it was done in makes way for the next with no write to clear it. Doing it twice in one turn,
  // or keeping what completed it, isn't doing it again.
  @Test func aTaskDoneAgainInALaterTurnTellsAgain() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let (garden, dig) = (UUID(), UUID())
        let daily = RepeatRule(
          every: 1,
          .schedule(.any, missed: .move),
          zone: "America/Los_Angeles"
        )
        try await run.ann.assign(
          garden,
          "Garden",
          to: .second,
          at: noon,
          Self.project.merging([.due: .string("2026-12-25"), .repeats: daily.value]) { $1 }
        )
        try await run.ann.assign(
          dig,
          "Dig",
          to: .second,
          at: noon,
          [.project: .id(garden), .notifyWhenDone: .bool(true)]
        )
        for day in 0..<3 {
          let time = noon + day * 24 * hour
          try await run.ben.complete(dig, at: time + 1)
          #expect(try await run.pushes().compactMap(\.title) == ["Ben finished a task"])
          try await run.ben.complete(dig, at: time + 2)
          try await run.ben.edit(
            dig,
            at: time + 3,
            [.completedAt: .integer(time + 2), .completedBy: .id(Person.second.id)]
          )
          #expect(try await run.pushes().compactMap(\.title).isEmpty)
          run.advance(by: 24 * hour)
        }
      }
    }
  }

  // The next turn clears it, and putting the project back restores it, which isn't doing it again.
  @Test func aTaskGivenBackItsCompletionTellsNobodyAgain() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let (garden, dig) = (UUID(), UUID())
        try await run.ann.assign(garden, "Garden", to: .second, at: noon, Self.project)
        try await run.ann.assign(
          dig,
          "Dig",
          to: .second,
          at: noon,
          [.project: .id(garden), .notifyWhenDone: .bool(true)]
        )
        try await run.ben.complete(dig, at: noon + 1)
        #expect(try await run.pushes().map(\.title) == ["Ben finished a task"])
        try await run.ben.edit(dig, at: noon + 2, [.completedAt: .null])
        try await run.ben.edit(
          dig,
          at: noon + 3,
          [.completedAt: .integer(noon + 1), .completedBy: .id(Person.second.id)]
        )
        try await run.expectSent([])
        try await run.ben.edit(dig, at: noon + 4, [.completedAt: .null])
        try await run.ben.complete(dig, at: noon + 5)
        #expect(try await run.pushes().map(\.title) == ["Ben finished a task"])
      }
    }
  }
}
