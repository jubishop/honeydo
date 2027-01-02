import AppSync
import AppSyncHarness
import AppSyncPhone
import AppSyncServer
import FakeAPNs
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

// What the two people hear once edits that their phones made apart have merged, and what a
// notification's buttons come to, with a stand-in for Apple.
@Suite(.timeLimit(.minutes(5)))
struct NotificationTests {
  // Ann assigned Ben the dishes, due in an hour, and hears when they are done.
  struct Outcome: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let actions: [RaceTests.Action]
    // What each hears, when Ann's phone syncs first and when Ben's does.
    let annFirst: [String]
    let benFirst: [String]
  }

  static let done = "Ann: Ben finished a task"

  private static let outcomes: [Outcome] = [
    Outcome(
      testDescription: "Nothing changes",
      actions: [],
      annFirst: ["Ben: Dishes, 60"],
      benFirst: ["Ben: Dishes, 60"]
    ),
    Outcome(
      testDescription: "Snoozed before its assigner changes when it is due",
      actions: [
        .ben(at: 10) { ben, dishes in try ben.household.perform(.inAnHour, on: dishes) },
        .ann(at: 20) { ann, _ in try ann.edit("Dishes") { $0.due = Due(at: minute(120)) } },
      ],
      annFirst: ["Ben: Dishes, 120"],
      benFirst: ["Ben: Dishes, 120"]
    ),
    Outcome(
      testDescription: "Snoozed after its assigner changes when it is due",
      actions: [
        .ann(at: 10) { ann, _ in try ann.edit("Dishes") { $0.due = Due(at: minute(120)) } },
        .ben(at: 60) { ben, dishes in try ben.household.perform(.inAnHour, on: dishes) },
      ],
      annFirst: ["Ben: Dishes, 120", "Ben: Dishes, 61"],
      benFirst: ["Ben: Dishes, 120", "Ben: Dishes, 61"]
    ),
    Outcome(
      testDescription: "Marked done while its assigner moves the due time",
      actions: [
        .ben(at: 10) { ben, dishes in try ben.household.perform(.done, on: dishes) },
        .ann(at: 20) { ann, _ in try ann.edit("Dishes") { $0.due = Due(at: minute(120)) } },
      ],
      annFirst: [done],
      benFirst: [done]
    ),
    Outcome(
      testDescription: "Marked done after it was deleted",
      actions: [
        .ann(at: 10) { ann, _ in try ann.delete("Dishes") },
        .ben(at: 20) { ben, dishes in try ben.household.perform(.done, on: dishes) },
      ],
      annFirst: [],
      benFirst: [done]
    ),
    Outcome(
      testDescription: "Snoozed after it was deleted",
      actions: [
        .ann(at: 10) { ann, _ in try ann.delete("Dishes") },
        .ben(at: 20) { ben, dishes in try ben.household.perform(.inAnHour, on: dishes) },
      ],
      annFirst: [],
      benFirst: []
    ),
    Outcome(
      testDescription: "Deleted and put back before its due time",
      actions: [
        .ann(at: 10) { ann, _ in try ann.delete("Dishes") },
        .ann(at: 20) { ann, _ in try ann.restore("Dishes") },
      ],
      annFirst: ["Ben: Dishes, 60"],
      benFirst: ["Ben: Dishes, 60"]
    ),
    Outcome(
      testDescription: "Done by its assigner",
      actions: [.ann(at: 10) { ann, _ in try ann.complete("Dishes") }],
      annFirst: [],
      benFirst: []
    ),
    // She is told of it only when she might not know.
    Outcome(
      testDescription: "Done by both people",
      actions: [
        .ben(at: 10) { ben, _ in try ben.complete("Dishes") },
        .ann(at: 20) { ann, _ in try ann.complete("Dishes") },
      ],
      annFirst: [],
      benFirst: [done]
    ),
    Outcome(
      testDescription: "Moved to its assigner's own list before its due time",
      actions: [.ann(at: 10) { ann, _ in try ann.edit("Dishes") { $0.list = .owner } }],
      annFirst: ["Ann: Dishes, 60"],
      benFirst: ["Ann: Dishes, 60"]
    ),
    Outcome(
      testDescription: "Assigned back before its due time",
      actions: [.ben(at: 10) { ben, _ in try ben.edit("Dishes") { $0.list = .owner } }],
      annFirst: [],
      benFirst: []
    ),
  ]

  @Test(arguments: outcomes, [false, true])
  func eachHearsWhatTheEditsComeTo(outcome: Outcome, isBenFirst: Bool) async throws {
    try await withNotifiedPhones { run in
      let (ann, ben) = (run.ann, run.ben)
      ann.time.set(-20)
      try ann.add("Dishes", to: .second, due: Due(at: minute(60))) { $0.notifyWhenDone = true }
      let dishes = try ann.task("Dishes").id
      #expect(try await run.server.settle(ann, ben) == [])
      for action in outcome.actions {
        let phone = action.phone == .ann ? ann : ben
        phone.time.set(action.time)
        try action.act(phone, dishes)
      }
      let order = isBenFirst ? [ben, ann] : [ann, ben]
      // The first phone's edits are heard before the second's arrive.
      #expect(await order[0].sync() == .synced)
      var heard = try await run.heard()
      #expect(try await run.server.settle(order[1], order[0]) == [])
      heard += try await run.heard(over: 4 * 60)
      #expect(heard.sorted() == (isBenFirst ? outcome.benFirst : outcome.annFirst))
    }
  }

  // Ann assigns Ben a task that starts in half an hour and is due in one, with some of the form's
  // switches on, and he does it in three.
  @Test(
    arguments: [
      ([], []),
      ([.notifyWhenStarts], ["Ben: Dishes, 30"]),
      ([.notifyWhenDue], ["Ben: Dishes, 60"]),
      ([.notifyAt, .remindEvery], ["Ben: Dishes, 120", "Ben: Dishes, 180"]),
      (
        [.notifyWhenStarts, .remindEvery],
        ["Ben: Dishes, 150", "Ben: Dishes, 30", "Ben: Dishes, 90"]
      ),
      ([.notifyNow], ["Ben: Ann assigned you a task"]),
      ([.notifyWhenDone], [done]),
      (
        [.notifyWhenStarts, .notifyWhenDue, .remindEvery, .notifyNow, .notifyWhenDone],
        [
          done, "Ben: Ann assigned you a task", "Ben: Dishes, 120", "Ben: Dishes, 180",
          "Ben: Dishes, 30", "Ben: Dishes, 60",
        ]
      ),
      // An older build's "At another time".
      ([.notifyAt], ["Ben: Dishes, 120"]),
    ] as [(Set<FieldName>, [String])]
  )
  func theFormsSwitchesSayWhatEachHears(switches: Set<FieldName>, heard: [String]) async throws {
    try await withNotifiedPhones { run in
      let (ann, ben) = (run.ann, run.ben)
      try ann.add("Dishes", to: .second, due: Due(at: minute(60))) { draft in
        draft.start = Due(at: minute(30))
        draft.notifyWhenStarts = switches.contains(.notifyWhenStarts)
        draft.notifyWhenDue = switches.contains(.notifyWhenDue)
        if switches.contains(.notifyAt) { draft.notifyAt = milliseconds(minute(120)) }
        if switches.contains(.remindEvery) { draft.remindEvery = every(1, .hour) }
        draft.notifyNow = switches.contains(.notifyNow)
        draft.notifyWhenDone = switches.contains(.notifyWhenDone)
      }
      #expect(try await run.server.settle(ann, ben) == [])
      var all = try await run.heard()
      all += try await run.heard(over: 3 * 60)
      ben.time.set(3 * 3600)
      try ben.complete("Dishes")
      #expect(await ben.sync() == .synced)
      all += try await run.heard(over: 2 * 60)
      #expect(all.sorted() == heard)
    }
  }

  // Ann assigns Ben a task in his project, and either of them takes it out, she also before her phone syncs.
  @Test(arguments: [(Person.owner, false), (.owner, true), (.second, true)])
  func takingATaskOutOfAProjectAssignsNothing(by person: Person, isHeardFirst: Bool) async throws {
    try await withNotifiedPhones { run in
      let (ann, ben) = (run.ann, run.ben)
      try await Self.assignInAProject(by: ann, to: ben, on: run.server) { $0.notifyNow = true }
      let assigned = ["Ben: Ann assigned you a task"]
      if isHeardFirst {
        #expect(try await run.server.settle(ann, ben) == [])
        #expect(try await run.heard() == assigned)
      }
      let phone = person == .owner ? ann : ben
      phone.time.set(30)
      try phone.edit("Dishes") { $0.project = nil }
      #expect(try await run.server.settle(phone, person == .owner ? ben : ann) == [])
      #expect(try await run.heard() == (isHeardFirst ? [] : assigned))
      for phone in [ann, ben] { #expect(try phone.open(.second) == ["Dishes", "Kitchen"]) }
    }
  }

  // Ben does it while Ann, whose phone hasn't heard, takes it out of his project.
  @Test(arguments: [false, true])
  func aTaskDoneBeforeItLeftItsProjectTellsItsAssigner(isBenFirst: Bool) async throws {
    try await withNotifiedPhones { run in
      let (ann, ben) = (run.ann, run.ben)
      try await Self.assignInAProject(by: ann, to: ben, on: run.server) {
        $0.notifyWhenDone = true
      }
      #expect(try await run.server.settle(ann, ben) == [])
      ben.time.set(20)
      try ben.complete("Dishes")
      ann.time.set(30)
      try ann.edit("Dishes") { $0.project = nil }
      let order = isBenFirst ? [ben, ann] : [ann, ben]
      #expect(try await run.server.settle(order[0], order[1]) == [])
      #expect(try await run.heard() == [Self.done])
      for phone in [ann, ben] { #expect(try phone.completed(.second) == ["Dishes"]) }
    }
  }

  // Ben's project is done with the dishes, and he puts it back, which gives them back what completed them.
  // One of them takes the dishes out before the phones sync again.
  @Test(arguments: Person.allCases, [false, true])
  func aTaskGivenBackAsItLeavesItsProjectTellsNobodyAgain(
    by person: Person,
    isBenFirst: Bool
  ) async throws {
    try await withNotifiedPhones { run in
      let (ann, ben) = (run.ann, run.ben)
      try await Self.assignInAProject(by: ann, to: ben, on: run.server, isDaily: true) {
        $0.notifyWhenDone = true
      }
      #expect(try await run.server.settle(ann, ben) == [])
      ben.time.set(20)
      try ben.complete("Dishes")
      #expect(try await run.server.settle(ben, ann) == [])
      #expect(try await run.heard() == [Self.done])
      ben.time.set(30)
      try ben.complete("Kitchen")
      #expect(try await run.server.settle(ben, ann) == [])
      ben.time.set(40)
      try ben.household.setCompleted(ben.task("Kitchen").id, false)
      let phone = person == .owner ? ann : ben
      phone.time.set(50)
      try phone.edit("Dishes") { $0.project = nil }
      let order = isBenFirst ? [ben, ann] : [ann, ben]
      #expect(try await run.server.settle(order[0], order[1]) == [])
      #expect(try await run.heard() == [])
      for phone in [ann, ben] { #expect(try phone.completed(.second) == ["Dishes"]) }
    }
  }

  // The turn that Ben did it in makes way for the next, in which he does it again and takes it out, or into
  // another project, before his phone syncs.
  @Test(arguments: [nil, "Garage"])
  func aTaskDoneAgainBeforeItLeftItsProjectTellsItsAssigner(for other: String?) async throws {
    try await withNotifiedPhones { run in
      let (ann, ben) = (run.ann, run.ben)
      try await Self.assignInAProject(by: ann, to: ben, on: run.server, isDaily: true) {
        $0.notifyWhenDone = true
      }
      #expect(try await run.server.settle(ann, ben) == [])
      ben.time.set(20)
      try ben.complete("Dishes")
      if let other { try ben.add(other, to: .second) { $0.isProject = true } }
      #expect(try await run.server.settle(ben, ann) == [])
      #expect(try await run.heard() == [Self.done])
      let day = 24 * 3600
      run.clock.advance(by: .seconds(day))
      ben.time.set(day + 20)
      try ben.complete("Dishes")
      ben.time.set(day + 30)
      let project = try other.map { try ben.task($0).id }
      try ben.edit("Dishes") { $0.project = project }
      #expect(try await run.server.settle(ben, ann) == [])
      #expect(try await run.heard() == [Self.done])
    }
  }

  // What Ben does to his daily project before his phone syncs, once he did the dishes in it.
  struct TurnEnd: Sendable, CustomTestStringConvertible {
    let testDescription: String
    // Whether Ann had heard that he did them in an earlier turn, which made way.
    var isDoneAgain = true
    let edit: @Sendable (TestPhone) throws -> Void
  }

  private static let turnEnds: [TurnEnd] = [
    TurnEnd(testDescription: "Finished", isDoneAgain: false) { try $0.complete("Kitchen") },
    TurnEnd(testDescription: "Finished, once done again") { try $0.complete("Kitchen") },
    TurnEnd(testDescription: "Given a new date, once done again", edit: redate),
    TurnEnd(testDescription: "Finished without them, once done again") { ben in
      try ben.edit("Dishes") { $0.project = nil }
      try ben.complete("Kitchen")
    },
    TurnEnd(testDescription: "Given a new date without them, once done again") { ben in
      try ben.edit("Dishes") { $0.project = nil }
      try redate(ben)
    },
  ]

  @Sendable private static func redate(_ ben: TestPhone) throws {
    let day = Day(PhoneTime.start, in: ben.household.calendar)
    try ben.edit("Kitchen") { $0.due = .day(day.adding(days: 5)) }
  }

  @Test(arguments: turnEnds)
  func aTaskDoneBeforeItsProjectMovesOnTellsItsAssigner(end: TurnEnd) async throws {
    try await withNotifiedPhones { run in
      let (ann, ben) = (run.ann, run.ben)
      try await Self.assignInAProject(by: ann, to: ben, on: run.server, isDaily: true) {
        $0.notifyWhenDone = true
      }
      #expect(try await run.server.settle(ann, ben) == [])
      var time = 0
      if end.isDoneAgain {
        ben.time.set(20)
        try ben.complete("Dishes")
        #expect(try await run.server.settle(ben, ann) == [])
        #expect(try await run.heard() == [Self.done])
        time = 24 * 3600
        run.clock.advance(by: .seconds(time))
      }
      ben.time.set(time + 20)
      try ben.complete("Dishes")
      ben.time.set(time + 30)
      try end.edit(ben)
      #expect(try await run.server.settle(ben, ann) == [])
      #expect(try await run.heard() == [Self.done])

      // Putting the project back gives them back what completed them, if they are in it.
      ben.time.set(time + 40)
      if try ben.task("Kitchen").wasDone {
        try ben.household.setCompleted(ben.task("Kitchen").id, false)
      }
      for _ in 0..<2 { #expect(try await run.server.settle(ben, ann) == []) }
      #expect(try await run.heard() == [])
    }
  }

  // Ben finishes the project on two days, and does the dishes on both, before his phone syncs. Ann had heard of
  // the first time.
  @Test func aTaskDoneAfterItsProjectMovedOnTellsItsAssigner() async throws {
    try await withNotifiedPhones { run in
      let (ann, ben) = (run.ann, run.ben)
      try await Self.assignInAProject(by: ann, to: ben, on: run.server, isDaily: true) {
        $0.notifyWhenDone = true
      }
      #expect(try await run.server.settle(ann, ben) == [])
      ben.time.set(20)
      try ben.complete("Dishes")
      #expect(try await run.server.settle(ben, ann) == [])
      #expect(try await run.heard() == [Self.done])
      ben.time.set(30)
      try ben.complete("Kitchen")
      // Already for the next day's turn.
      ben.time.set(40)
      try ben.complete("Dishes")
      #expect(try await run.server.settle(ben, ann) == [])
      #expect(try await run.heard() == [Self.done])
    }
  }

  // Ann does the dishes herself, in one turn or again in a later one, and finishes Ben's project before her
  // phone syncs.
  @Test(arguments: [false, true])
  func aTaskThatItsAssignerDidBeforeItsProjectMovesOnTellsNobody(isDoneAgain: Bool) async throws {
    try await withNotifiedPhones { run in
      let (ann, ben) = (run.ann, run.ben)
      try await Self.assignInAProject(by: ann, to: ben, on: run.server, isDaily: true) {
        $0.notifyWhenDone = true
      }
      #expect(try await run.server.settle(ann, ben) == [])
      var time = 0
      if isDoneAgain {
        ben.time.set(20)
        try ben.complete("Dishes")
        #expect(try await run.server.settle(ben, ann) == [])
        #expect(try await run.heard() == [Self.done])
        time = 24 * 3600
        run.clock.advance(by: .seconds(time))
      }
      ann.time.set(time + 20)
      try ann.complete("Dishes")
      ann.time.set(time + 30)
      try ann.complete("Kitchen")
      #expect(try await run.server.settle(ann, ben) == [])
      #expect(try await run.heard() == [])
    }
  }

  // How Ben takes back that he did the dishes.
  enum TakenBack: CaseIterable { case unchecked, skipped }

  // Ann heard that he did them. Her phone, which hasn't heard that he took that back, finishes his project with
  // them done.
  @Test(arguments: TakenBack.allCases)
  func aTaskTakenBackBeforeTheOtherPhoneFinishesItsProjectTellsNobodyAgain(
    how: TakenBack
  ) async throws {
    try await withNotifiedPhones { run in
      let (ann, ben) = (run.ann, run.ben)
      try await Self.assignInAProject(by: ann, to: ben, on: run.server, isDaily: true) {
        $0.notifyWhenDone = true
      }
      #expect(try await run.server.settle(ann, ben) == [])
      ben.time.set(20)
      try ben.complete("Dishes")
      #expect(try await run.server.settle(ben, ann) == [])
      #expect(try await run.heard() == [Self.done])
      ben.time.set(30)
      switch how {
      case .unchecked: try ben.household.setCompleted(ben.task("Dishes").id, false)
      case .skipped: try ben.skip("Kitchen")
      }
      ann.time.set(40)
      try ann.complete("Kitchen")
      #expect(try await run.server.settle(ben, ann) == [])
      #expect(try await run.heard() == [])
    }
  }

  // Ben did the dishes the day before he puts them into his project, where they stay done for the turn it is on.
  // He unchecks them and does them again in that turn before his phone syncs, which counts as once.
  @Test func aTaskThatCameDoneAndIsDoneAgainInThatTurnTellsNobodyAgain() async throws {
    try await withNotifiedPhones { run in
      let (ann, ben) = (run.ann, run.ben)
      try await Self.assignInAProject(by: ann, to: ben, on: run.server, isDaily: true) {
        $0.notifyWhenDone = true
        $0.project = nil
      }
      #expect(try await run.server.settle(ann, ben) == [])
      ben.time.set(20)
      try ben.complete("Dishes")
      #expect(try await run.server.settle(ben, ann) == [])
      #expect(try await run.heard() == [Self.done])
      let day = 24 * 3600
      run.clock.advance(by: .seconds(day))
      ben.time.set(day + 20)
      let kitchen = try ben.task("Kitchen").id
      try ben.edit("Dishes") { $0.project = kitchen }
      #expect(try await run.server.settle(ben, ann) == [])
      #expect(try ann.task("Dishes").isCompleted)
      ben.time.set(day + 30)
      try ben.household.setCompleted(ben.task("Dishes").id, false)
      ben.time.set(day + 40)
      try ben.complete("Dishes")
      #expect(try await run.server.settle(ben, ann) == [])
      #expect(try await run.heard() == [])
    }
  }

  // Both phones have Ben's project, and only Ann's the dishes that she then adds to it. The turns of a daily one
  // that nobody did make way.
  static func assignInAProject(
    by ann: TestPhone,
    to ben: TestPhone,
    on server: TestServer,
    isDaily: Bool = false,
    _ change: (inout TaskDraft) -> Void
  ) async throws {
    try ben.add("Kitchen", to: .second) { draft in
      draft.isProject = true
      guard isDaily else { return }
      draft.due = .day(Day(PhoneTime.start, in: ben.household.calendar))
      draft.repeats = RepeatRule(
        every: 1,
        .schedule(.any, missed: .move),
        zone: "America/Los_Angeles"
      )
    }
    #expect(try await server.settle(ben, ann) == [])
    ann.time.set(10)
    let kitchen = try ann.task("Kitchen").id
    try ann.add("Dishes", to: .second) { draft in
      draft.project = kitchen
      change(&draft)
    }
  }

  // Ben's app was closed since before Ann assigned the task. He snoozes its notification without a
  // connection, and then opens the app with one.
  @MainActor
  @Test func aButtonPressedOfflineAppliesOnceThePhoneReconnects() async throws {
    try await withNotifiedPhones { @MainActor run throws in
      let (ann, ben) = (run.ann, run.ben)
      let system = FakeNotificationSystem(.allowed)
      let app = ben.app(notifications: system, sleeper: run.clock)
      defer {
        app.setActive(false)
        app.sync.stop()
      }
      ann.time.set(-20)
      try ann.add("Dishes", to: .second, due: Due(at: minute(60)))
      #expect(await ann.sync() == .synced)
      run.clock.advance(by: .seconds(3600))
      #expect(try await run.heard() == ["Ben: Dishes, 60"])
      let push = try #require(run.apns.received.first { $0.title == "Dishes" })
      let dishes = try #require(push.taskID.flatMap(UUID.init(uuidString:)))
      let action = try #require(PushCategory(rawValue: push.category ?? "")?.actions[1])

      ben.time.set(3700)
      ben.link.goOffline()
      let pressed = Task { await app.notifications.perform(action, on: dishes) }
      await until { app.sync.status == .offline }
      pressed.cancel()
      await pressed.value
      #expect(system.hasSendingRequest)

      ben.link.reconnect()
      app.setActive(true)
      #expect(await ben.sync() == .synced)
      run.clock.advance(by: .seconds(3700))
      #expect(try await run.heard() == ["Ben: Dishes, 121"])
    }
  }

  // How Ann takes the dishes off Ben's list, and puts them back on it.
  enum Return: CaseIterable {
    case deleted, completed, moved

    func takeOff(_ ann: TestPhone) throws {
      switch self {
      case .deleted: try ann.delete("Dishes")
      case .completed: try ann.complete("Dishes")
      case .moved: try ann.edit("Dishes") { $0.list = .owner }
      }
    }

    func putBack(_ ann: TestPhone) throws {
      switch self {
      case .deleted: try ann.restore("Dishes")
      case .completed: try ann.household.setCompleted(ann.task("Dishes").id, false)
      case .moved:
        try ann.edit("Dishes") {
          $0.list = .second
          $0.notifyAt = milliseconds(minute(60))
        }
      }
    }
  }

  // Ben's phone knows that the dishes left his list, but not that they are back, when their reminder
  // comes. Its button does what it says all the same.
  @MainActor
  @Test(arguments: Return.allCases)
  func aButtonWorksBeforeThePhoneHearsThatItsTaskIsBack(after way: Return) async throws {
    try await withNotifiedPhones { @MainActor run throws in
      let (ann, ben) = (run.ann, run.ben)
      let app = ben.app(notifications: FakeNotificationSystem(.allowed), sleeper: run.clock)
      defer { app.sync.stop() }
      try ann.add("Dishes", to: .second) { $0.notifyAt = milliseconds(minute(60)) }
      let dishes = try ann.task("Dishes").id
      #expect(try await run.server.settle(ann, ben) == [])
      ann.time.set(10)
      try way.takeOff(ann)
      #expect(try await run.server.settle(ann, ben) == [])
      #expect(try ben.open(.second).isEmpty)
      ann.time.set(20)
      try way.putBack(ann)
      #expect(await ann.sync() == .synced)
      run.clock.advance(by: .seconds(3600))
      #expect(try await run.heard() == ["Ben: Dishes, 60"])

      ben.time.set(3700)
      await app.notifications.perform(.done, on: dishes)
      #expect(try await run.server.settle(ann, ben) == [])
      for phone in [ann, ben] {
        #expect(try phone.completed(.second) == ["Dishes"])
        #expect(try phone.task("Dishes").completedBy == .second)
      }
    }
  }

  // Ann's phone knows that a task was deleted, but not that Ben has put it back since, taken it, and hidden
  // it. The button leaves his task alone.
  @MainActor
  @Test func aButtonDoesNothingToATaskThatCameBackHidden() async throws {
    try await withPhones { @MainActor server, ann, ben, other throws in
      let app = ann.app(notifications: FakeNotificationSystem(.allowed))
      defer { app.sync.stop() }
      try ann.add("Gift", to: .owner)
      let gift = try ann.task("Gift").id
      try ann.delete("Gift")
      #expect(try await server.settle(ann, ben, other) == [])
      ben.time.set(10)
      try ben.restore("Gift")
      try ben.edit("Gift") {
        $0.list = .second
        $0.isPrivate = true
      }
      #expect(await ben.sync() == .synced)

      ann.time.set(20)
      await app.notifications.perform(.done, on: gift)
      #expect(try await server.settle(ann, ben, other) == [])
      #expect(try ann.records().isEmpty)
      #expect(try ben.open(.second) == ["Gift"])
    }
  }

  // Ben takes a task that Ann's phone still shows a reminder for, and hides it. Left there, its Done
  // would complete his task. One that her phone has yet to pull keeps its own.
  @MainActor
  @Test func aTaskTakenAndHiddenTakesItsNotificationsAlong() async throws {
    try await withPhones { @MainActor server, ann, ben, other throws in
      try ann.add("Gift", to: .owner)
      #expect(try await server.settle(ann, ben, other) == [])
      let system = FakeNotificationSystem(.allowed)
      let app = ann.app(notifications: system)
      defer { app.sync.stop() }
      let reminders = try [ann.task("Gift").id, UUID()]
        .map { task in
          DeliveredNotification(
            id: task.uuidString,
            content: NotificationContent(category: .reminder, task: task)
          )
        }
      system.shown = reminders
      app.notifications.timeChanged()
      await app.notifications.tidying?.value
      #expect(system.shown == reminders)

      let (clears, clear) = AsyncStream.makeStream(of: Void.self)
      system.cleared = { clear.finish() }
      ben.time.set(10)
      try ben.edit("Gift") {
        $0.list = .second
        $0.isPrivate = true
      }
      #expect(try await server.settle(ben, ann, other) == [])
      #expect(try ann.records().isEmpty)
      for await _ in clears {}
      #expect(system.shown == Array(reminders.suffix(1)))
    }
  }

  // The app's own registration reaches the server's route, and moves with the phone.
  @MainActor
  @Test func aPhoneThatChangesHandsHearsForItsNewPerson() async throws {
    try await withNotifiedPhones { @MainActor run throws in
      let phone = try TestPhone(of: .owner)
      phone.link.connect(run.ann.link.client)
      let app = phone.app(notifications: FakeNotificationSystem(.allowed), sleeper: run.clock)
      defer {
        app.setActive(false)
        app.sync.stop()
        phone.remove()
      }
      app.setActive(true)
      await app.notifications.opening?.value
      app.notifications.received(token: Data(repeating: 0xCD, count: 32))
      let token = String(repeating: "cd", count: 32)
      func hears(_ person: Person, _ title: String) async throws -> Bool {
        let assigner = person == .owner ? run.ben : run.ann
        try assigner.write(
          UUID(),
          [
            .title: .string(title), .list: .id(person.id), .assignedBy: .id(person.other.id),
            .notifyNow: .bool(true),
          ]
        )
        #expect(await assigner.sync() == .synced)
        _ = try await run.heard()
        return run.apns.received.contains { $0.token == token && $0.body == title }
      }
      await app.notifications.registering?.value
      #expect(try await hears(.owner, "Rake"))

      app.openSettings(for: Viewer(person: .owner, names: names))
      let settings = try #require(app.settings)
      settings.selection = .second
      await settings.change?.value
      #expect(settings.failure == nil)
      await app.notifications.registering?.value
      #expect(try await !hears(.owner, "Gutters"))
      #expect(try await hears(.second, "Library"))
    }
  }
}
