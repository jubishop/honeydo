import AppSync
import FakeAPNs
import Foundation
import HoneydoServer
import HoneydoSync
import Testing

// What a project and the tasks in it notify of, and what the badges count of them.
@Suite(.timeLimit(.minutes(5)))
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

  // What taking a task out of a project writes when it stays on the same person's list, and assigned.
  private static let takenOut: [FieldName: FieldValue] = [
    .project: .null, .list: .id(Person.second.id), .position: .string("5"),
  ]

  // Ann assigns Ben a task in his project, and either of them takes it out, she also before her phone syncs.
  @Test(arguments: [(Person.owner, false), (.owner, true), (.second, false)])
  func takingATaskOutAssignsNothing(by person: Person, isHeardAtOnce: Bool) async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let (garden, dig) = (UUID(), UUID())
        try await run.ben.add(garden, "Garden", at: noon, Self.project)
        let assignment: [FieldName: FieldValue] = [
          .project: .id(garden), .notifyNow: .bool(true),
        ]
        let assigned = ["Ben: Ann assigned you a task / Dig (0)"]
        let phone = person == .owner ? run.ann : run.ben
        if isHeardAtOnce {
          try await run.ann.assign(
            dig,
            "Dig",
            to: .second,
            at: noon + 1,
            assignment,
            then: phone.write(dig, at: noon + 2, Self.takenOut)
          )
          try await run.expectSent(assigned)
        } else {
          try await run.ann.assign(dig, "Dig", to: .second, at: noon + 1, assignment)
          try await run.expectSent(assigned)
          try await phone.edit(dig, at: noon + 2, Self.takenOut)
          try await run.expectSent([])
        }
        // Assigned anew, it says so again.
        try await run.ann.take(dig, at: noon + 3)
        try await run.ann.assign(dig, nil, to: .second, at: noon + 4, [.notifyNow: .bool(true)])
        try await run.expectSent(assigned)
      }
    }
  }

  // Ben's phone, which had no connection, sends what he did before then.
  @Test func aTaskDoneBeforeItWasTakenOutTellsItsAssigner() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let (garden, dig) = (UUID(), UUID())
        try await run.ben.add(garden, "Garden", at: noon, Self.project)
        try await run.ann.assign(
          dig,
          "Dig",
          to: .second,
          at: noon + 1,
          [.project: .id(garden), .notifyWhenDone: .bool(true)]
        )
        try await run.ann.edit(dig, at: noon + 3, Self.takenOut)
        try await run.ben.complete(dig, at: noon + 2)
        try await run.expectSent(["Ann: Ben finished a task / Dig (0)"])
      }
    }
  }

  // Without Apple's settings, both wait.
  @Test func takingATaskOutLeavesWhatWaitsToBeSent() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session(hasKey: false) { run in
        try await run.register()
        let (garden, dig, weed) = (UUID(), UUID(), UUID())
        try await run.ben.add(garden, "Garden", at: noon, Self.project)
        for (task, title, notify) in [
          (dig, "Dig", FieldName.notifyNow), (weed, "Weed", .notifyWhenDone),
        ] {
          try await run.ann.assign(
            task,
            title,
            to: .second,
            at: noon + 1,
            [.project: .id(garden), notify: .bool(true)]
          )
        }
        try await run.ben.complete(weed, at: noon + 2)
        for task in [dig, weed] { try await run.ann.edit(task, at: noon + 3, Self.takenOut) }
      }
      try await household.session { run in
        try await run.expectSent([
          "Ann: Ben finished a task / Weed (0)", "Ben: Ann assigned you a task / Dig (0)",
        ])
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
        // He takes it out too before his phone syncs.
        let time = noon + 3 * 24 * hour
        try await run.ben.edit(
          dig,
          at: time + 1,
          [.completedAt: .integer(time + 1), .completedBy: .id(Person.second.id)],
          then: run.ben.write(dig, at: time + 2, Self.takenOut)
        )
        #expect(try await run.pushes().compactMap(\.title) == ["Ben finished a task"])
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

  // Ann takes it out before the server hears that Ben put the project back, or he does before his phone syncs.
  @Test(arguments: Person.allCases)
  func aTaskGivenBackItsCompletionAsItIsTakenOutTellsNobodyAgain(by person: Person) async throws {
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
        let phone = person == .owner ? run.ann : run.ben
        let takenOut = phone.write(dig, at: noon + 4, Self.takenOut)
        if person == .owner { #expect(try await phone.push(takenOut).isEmpty) }
        try await run.ben.edit(
          dig,
          at: noon + 3,
          [.completedAt: .integer(noon + 1), .completedBy: .id(Person.second.id)],
          then: person == .second ? takenOut : nil
        )
        try await run.expectSent([])
        try await run.ben.edit(dig, at: noon + 5, [.completedAt: .null])
        try await run.ben.complete(dig, at: noon + 6)
        #expect(try await run.pushes().map(\.title) == ["Ben finished a task"])
      }
    }
  }

  private static let daily = RepeatRule(
    every: 1,
    .schedule(.any, missed: .move),
    zone: "America/Los_Angeles"
  )

  // Ann assigns Ben a daily project and a task in it, and hears when he does the task.
  private static func assignDaily(_ garden: UUID, _ dig: UUID, by ann: Phone) async throws {
    try await ann.assign(
      garden,
      "Garden",
      to: .second,
      at: noon,
      project.merging([.due: .string("2026-12-25"), .repeats: daily.value]) { $1 }
    )
    try await ann.assign(
      dig,
      "Dig",
      to: .second,
      at: noon,
      [.project: .id(garden), .notifyWhenDone: .bool(true)]
    )
  }

  // What finishing the project writes on a task in it that a person completed, after the turns there were before.
  private static func finish(
    at time: Int,
    completed: (time: Int, person: Person),
    after turns: TurnChecks = TurnChecks()
  ) -> [FieldName: FieldValue] {
    var checks = turns
    checks.add(time, completedAt: completed.time, completer: completed.person, checked: [])
    return [.completedAt: .null, .turnChecks: checks.value]
  }

  // Each turn done keeps one completion, and only the last ten are kept, so there are never more of them than
  // before. His phone had no connection as he did both.
  @Test func eachTurnFinishedInTheSyncThatCompletesItTellsOnce() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let (garden, dig) = (UUID(), UUID())
        try await Self.assignDaily(garden, dig, by: run.ann)
        var checks = TurnChecks()
        for turn in 1...12 {
          run.advance(by: hour)
          let time = noon + turn * hour
          let done = (time: time, person: turn == 12 ? Person.owner : .second)
          let values = Self.finish(at: time + 1, completed: done, after: checks)
          checks = try #require(values[.turnChecks].flatMap(TurnChecks.init))
          try await run.ben.edit(dig, at: time + 1, values)
          // Ann did the last one herself.
          let told = try await run.pushes().compactMap(\.title)
          #expect(told == (turn == 12 ? [] : ["Ben finished a task"]))
        }
      }
    }
  }

  // What tells that the turn that Ann heard of has ended, by when Ben did the task again.
  enum End: CaseIterable { case finished, skipped, movedOn }

  // His phone sends the project before the task, with the dates it has by now.
  @Test(arguments: End.allCases)
  func aTaskDoneAgainOnceItsTurnEndedTellsAgain(end: End) async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let (garden, dig) = (UUID(), UUID())
        try await Self.assignDaily(garden, dig, by: run.ann)
        try await run.ben.complete(dig, at: noon + 1)
        #expect(try await run.pushes().compactMap(\.title) == ["Ben finished a task"])
        run.advance(by: 24 * hour)
        let again = noon + 24 * hour
        var values: [FieldName: FieldValue] = [
          .completedAt: .integer(again), .completedBy: .id(Person.second.id),
        ]
        switch end {
        case .finished:
          // He finished it again since.
          try await run.ben.edit(garden, at: again + 1, [.due: .string("2026-12-27")])
          values[.turnChecks] =
            Self.finish(at: noon + 2, completed: (noon + 1, .second))[.turnChecks]
        case .skipped:
          try await run.ben.edit(garden, at: noon + 2, [.due: .string("2026-12-26")])
        case .movedOn:
          var history = ItemHistory()
          let day = try #require(Day("2026-12-25"))
          history.add(.missed(day), [ItemHistory.Item(text: "Dig", isChecked: true)])
          try await run.ben.edit(
            garden,
            at: again + 1,
            [.due: .string("2026-12-31"), .itemHistory: history.value]
          )
        }
        try await run.ben.edit(dig, at: again, values)
        #expect(try await run.pushes().compactMap(\.title) == ["Ben finished a task"])
      }
    }
  }

  // Another phone of Ben's, which hadn't heard that he did it, completes it too, and then finishes the project
  // or gives it a new date.
  @Test(arguments: [false, true])
  func aTaskDoneTwiceInOneTurnTellsOnce(isFinished: Bool) async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let (garden, dig) = (UUID(), UUID())
        try await Self.assignDaily(garden, dig, by: run.ann)
        try await run.ben.complete(dig, at: noon + 1)
        #expect(try await run.pushes().compactMap(\.title) == ["Ben finished a task"])
        try await run.ben.edit(garden, at: noon + 3, [.due: .string("2026-12-26")])
        if isFinished {
          let values = Self.finish(at: noon + 3, completed: (noon + 2, .second))
          try await run.ben.edit(dig, at: noon + 3, values)
        } else {
          try await run.ben.complete(dig, at: noon + 2)
        }
        #expect(try await run.pushes().compactMap(\.title).isEmpty)
      }
    }
  }

  // Ann's phone, which hadn't heard, finished the project after he did it, and synced first, so her write clears
  // the task. Without Apple's settings, it waits, whatever else changes meanwhile.
  @Test(arguments: [false, true])
  func aTaskThatALaterWriteClearedTellsOnce(isHeardFirst: Bool) async throws {
    try await NotifiedHousehold.with { household in
      let (garden, dig) = (UUID(), UUID())
      try await household.session(hasKey: false) { run in
        try await run.register()
        try await Self.assignDaily(garden, dig, by: run.ann)
        if isHeardFirst {
          // In the turn before, which her phone knows that he finished.
          try await run.ben.complete(dig, at: noon + 1)
          let values = Self.finish(at: noon + 2, completed: (noon + 1, .second))
          try await run.ben.edit(dig, at: noon + 2, values)
        }
        try await run.ann.edit(dig, at: noon + 5, [.completedAt: .null])
        try await run.ben.complete(dig, at: noon + 4)
        try await run.ann.edit(dig, at: noon + 6, [.title: .string("Dig deep")])
      }
      try await household.session { run in
        let told = try await run.pushes().compactMap(\.title)
        #expect(told == Array(repeating: "Ben finished a task", count: isHeardFirst ? 2 : 1))
      }
    }
  }

  // Without Apple's settings, it waits. Finishing the project leaves it, and putting the task back drops it.
  @Test(arguments: [false, true])
  func finishingAProjectLeavesWhatWaitsToBeSent(isPutBack: Bool) async throws {
    try await NotifiedHousehold.with { household in
      try await household.session(hasKey: false) { run in
        try await run.register()
        let (garden, dig) = (UUID(), UUID())
        try await Self.assignDaily(garden, dig, by: run.ann)
        try await run.ben.complete(dig, at: noon + 1)
        let values = Self.finish(at: noon + 2, completed: (noon + 1, .second))
        try await run.ben.edit(dig, at: noon + 2, values)
        if isPutBack {
          try await run.ben.edit(
            dig,
            at: noon + 3,
            [.completedAt: .null, .turnChecks: TurnChecks().value]
          )
        }
      }
      try await household.session { run in
        let told = try await run.pushes().compactMap(\.title)
        #expect(told == (isPutBack ? [] : ["Ben finished a task"]))
      }
    }
  }

  // Nobody can take back what he did in a turn that was skipped. So it waits, though Ann's phone, which hadn't
  // heard, then finishes the project without it.
  @Test func aTaskDoneInASkippedTurnWaitsToBeSent() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session(hasKey: false) { run in
        try await run.register()
        let (garden, dig) = (UUID(), UUID())
        try await Self.assignDaily(garden, dig, by: run.ann)
        var (his, hers) = (TurnChecks(), TurnChecks())
        his.pass(noon + 2, completedAt: noon + 1, completer: .second)
        try await run.ben.edit(
          dig,
          at: noon + 2,
          [
            .completedAt: .null, .completedBy: .id(Person.second.id), .turnChecks: his.value,
          ]
        )
        hers.add(noon + 3, completedAt: nil, completer: nil, checked: [])
        try await run.ann.edit(
          dig,
          at: noon + 3,
          [.completedAt: .null, .turnChecks: hers.value]
        )
      }
      try await household.session { run in
        let told = try await run.pushes().compactMap(\.title)
        #expect(told == ["Ben finished a task"])
      }
    }
  }
}
