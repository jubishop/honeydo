import AppSyncHarness
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

// What Ann hears of the dishes, which she put into Ben's daily project, when the turn that someone did them in
// ends before a phone tells the server.
@Suite(.timeLimit(.minutes(5)))
struct TurnEndTests {
  enum Step: Sendable {
    case dishes, dishesUndone, dishesTakenOut, dishesDeleted, dishesRestored
    case nextDay
    case finished, skipped, redated, stopped, kept

    fileprivate func take(on phone: TestPhone) throws {
      switch self {
      case .dishes: try phone.complete("Dishes")
      case .dishesUndone: try phone.household.setCompleted(phone.task("Dishes").id, false)
      case .dishesTakenOut: try phone.edit("Dishes") { $0.project = nil }
      case .dishesDeleted: try phone.delete("Dishes")
      case .dishesRestored: try phone.restore("Dishes")
      case .nextDay: break
      case .finished: try phone.complete("Kitchen")
      case .skipped: try phone.skip("Kitchen")
      case .redated:
        let day = Day(PhoneTime.start, in: phone.household.calendar)
        try phone.edit("Kitchen") { $0.due = .day(day.adding(days: 5)) }
      case .stopped: try phone.edit("Kitchen") { $0.repeats = nil }
      case .kept:
        try phone.edit("Kitchen") {
          $0.repeats = RepeatRule(
            every: 1,
            .schedule(.any, missed: .keep),
            zone: "America/Los_Angeles"
          )
        }
      }
    }
  }

  // Both phones have the project and the dishes, and Ann may have heard that Ben did them in its first turn.
  private struct Kitchen {
    let run: NotifiedRun
    private var time = 10

    init(_ run: NotifiedRun, isHeard: Bool) async throws {
      self.run = run
      try await NotificationTests.assignInAProject(
        by: run.ann,
        to: run.ben,
        on: run.server,
        isDaily: true
      ) {
        $0.notifyWhenDone = true
      }
      #expect(try await run.server.settle(run.ann, run.ben) == [])
      guard isHeard else { return }
      try take([.dishes], on: run.ben)
      #expect(try await heard(syncing: run.ben, run.ann) == [NotificationTests.done])
    }

    // Takes these on a phone that has no connection, each a while after the last.
    mutating func take(_ steps: [Step], on phone: TestPhone) throws {
      for step in steps {
        if step == .nextDay {
          time += 24 * 3600
          run.clock.advance(by: .seconds(24 * 3600))
        }
        time += 10
        phone.time.set(time)
        try step.take(on: phone)
      }
    }

    func heard(syncing first: TestPhone, _ second: TestPhone) async throws -> [String] {
      #expect(try await run.server.settle(first, second) == [])
      return try await run.heard()
    }

    // Ann hears nothing more as the phones sync again, nor once someone puts back the project's last turn.
    mutating func expectNothingMore(puttingBackOn phone: TestPhone) async throws {
      #expect(try await heard(syncing: run.ben, run.ann) == [])
      guard try phone.task("Kitchen").wasDone else { return }
      time += 10
      phone.time.set(time)
      try phone.household.setCompleted(phone.task("Kitchen").id, false)
      #expect(try await heard(syncing: run.ben, run.ann) == [])
    }
  }

  private static let unheard: [[Step]] = [
    [.dishes, .nextDay, .finished],
    [.dishes, .nextDay, .redated],
    [.dishes, .nextDay, .skipped],
    [.dishes, .nextDay, .dishesTakenOut],
    [.dishes, .skipped],
    [.dishes, .dishesDeleted, .finished, .dishesRestored],
    [.dishes, .dishesDeleted, .skipped, .dishesRestored],
  ]

  // The second time counts only if something tells that a turn ended in between.
  private static let again: [[Step]] = [
    [.skipped, .dishes],
    [.skipped, .dishes, .finished],
    [.skipped, .dishes, .redated],
    [.skipped, .dishes, .skipped],
    [.nextDay, .dishes, .stopped],
    [.nextDay, .dishes, .kept],
    [.nextDay, .dishes, .nextDay, .finished],
    [.dishesUndone, .finished, .dishes],
    [.dishesUndone, .skipped, .dishes],
    [.dishesUndone, .nextDay, .dishes, .stopped],
    [.dishesDeleted, .finished, .dishesRestored, .dishes],
  ]

  // Ann isn't told of what she did herself.
  @Test(arguments: unheard.map { (false, $0) } + again.map { (true, $0) }, Person.allCases)
  func aTaskDoneInATurnThatEndedTellsItsAssignerOnce(
    story: (isHeard: Bool, steps: [Step]),
    by person: Person
  ) async throws {
    try await withNotifiedPhones { run in
      var kitchen = try await Kitchen(run, isHeard: story.isHeard)
      let phone = person == .owner ? run.ann : run.ben
      try kitchen.take(story.steps, on: phone)
      #expect(
        try await kitchen.heard(syncing: run.ben, run.ann)
          == (person == .owner ? [] : [NotificationTests.done])
      )
      try await kitchen.expectNothingMore(puttingBackOn: phone)
    }
  }

  // Ann did them herself in the first turn, which only the server has heard as Ben's phone tells of the next.
  @Test(arguments: [Step.finished, .skipped, .redated])
  func aTaskDoneAfterTheOtherPersonsTurnTellsItsAssignerOnce(end: Step) async throws {
    try await withNotifiedPhones { run in
      var kitchen = try await Kitchen(run, isHeard: false)
      try kitchen.take([.dishes], on: run.ann)
      try kitchen.take(end == .redated ? [.nextDay, end, .dishes] : [end, .dishes], on: run.ben)
      #expect(try await kitchen.heard(syncing: run.ann, run.ben) == [NotificationTests.done])
      try await kitchen.expectNothingMore(puttingBackOn: run.ben)
    }
  }

  // Ann's phone, which hasn't heard of it, ends the turn after he did them, and syncs first. What he took back
  // doesn't count.
  @Test(
    arguments: [
      ([.dishes], true), ([.dishes, .finished], true), ([.dishes, .skipped], true),
      ([.dishes, .dishesUndone], false),
    ] as [([Step], Bool)],
    [([], .finished), ([], .skipped), ([.nextDay], .finished)] as [([Step], Step)]
  )
  func aTaskDoneBeforeTheOtherPhoneEndedItsTurnTellsItsAssignerOnce(
    bens: (steps: [Step], isTold: Bool),
    anns: (before: [Step], end: Step)
  ) async throws {
    try await withNotifiedPhones { run in
      // In a later turn, she had heard that he did them in the one before.
      var kitchen = try await Kitchen(run, isHeard: !anns.before.isEmpty)
      try kitchen.take(anns.before + bens.steps, on: run.ben)
      try kitchen.take([anns.end], on: run.ann)
      #expect(
        try await kitchen.heard(syncing: run.ann, run.ben)
          == (bens.isTold ? [NotificationTests.done] : [])
      )
      try await kitchen.expectNothingMore(puttingBackOn: run.ann)
    }
  }

  // Ben's phone has heard from Ann's, whose clock is ahead, so until his own catches up, his edits all have the
  // same time and only their counters tell them apart.
  @Test(
    arguments: [(false, [.dishes, .skipped]), (true, [.skipped, .dishes])] as [(Bool, [Step])]
  )
  func aTurnThatEndsWhileTheOtherClockIsAheadTellsItsAssignerOnce(
    isHeard: Bool,
    steps: [Step]
  ) async throws {
    try await withNotifiedPhones { run in
      var kitchen = try await Kitchen(run, isHeard: isHeard)
      run.ann.time.set(3000)
      try run.ann.edit("Dishes") { $0.note = "The pans too" }
      #expect(try await kitchen.heard(syncing: run.ann, run.ben) == [])
      try kitchen.take(steps, on: run.ben)
      #expect(try await kitchen.heard(syncing: run.ben, run.ann) == [NotificationTests.done])
      try await kitchen.expectNothingMore(puttingBackOn: run.ben)
    }
  }
}
