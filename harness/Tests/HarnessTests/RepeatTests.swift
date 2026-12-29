import AppSync
import AppSyncHarness
import AppSyncPhone
import AppSyncServer
import FakeAPNs
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

// What becomes of a repeating task as phones act on it apart, and an older build among them.
@Suite(.timeLimit(.minutes(5)))
struct RepeatTests {
  // Every week from the hour after the phones' start, a Tuesday evening in Los Angeles.
  private static let first = minute(60)
  private static let second = minute(60 + 7 * 24 * 60)
  private static let third = minute(60 + 14 * 24 * 60)
  private static let weekly = RepeatRule(
    every: 1,
    .schedule(.week([3]), missed: .keep),
    zone: "America/Los_Angeles"
  )

  struct Race: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let actions: [RaceTests.Action]
    // What the task comes to, or nil for one that is gone.
    let title: String?
    var due: Date?
    var done: [Int] = []
    var completer = Person.second
  }

  // Seconds after the phones' start, as the history has them.
  private static func time(_ seconds: Int) -> Int { milliseconds(PhoneTime.start) + seconds * 1000 }

  private static let races: [Race] = [
    Race(
      testDescription: "Checked off while its assigner renames it",
      actions: [
        .ben(at: 10) { ben, _ in try ben.complete("Dishes") },
        .ann(at: 20) { ann, _ in try ann.edit("Dishes") { $0.title = "Dishes and pans" } },
      ],
      title: "Dishes and pans",
      due: second,
      done: [time(10)]
    ),
    // Hers is the later say on the date, and his on what was done.
    Race(
      testDescription: "Checked off before its assigner moves the date",
      actions: [
        .ben(at: 10) { ben, _ in try ben.complete("Dishes") },
        .ann(at: 20) { ann, _ in try ann.edit("Dishes") { $0.due = Due(at: minute(120)) } },
      ],
      title: "Dishes",
      due: minute(120),
      done: [time(10)]
    ),
    Race(
      testDescription: "Checked off after its assigner moves the date",
      actions: [
        .ann(at: 10) { ann, _ in try ann.edit("Dishes") { $0.due = Due(at: minute(120)) } },
        .ben(at: 20) { ben, _ in try ben.complete("Dishes") },
      ],
      title: "Dishes",
      due: second,
      done: [time(20)]
    ),
    Race(
      testDescription: "Checked off while its assigner stops it from repeating",
      actions: [
        .ben(at: 10) { ben, _ in try ben.complete("Dishes") },
        .ann(at: 20) { ann, _ in try ann.edit("Dishes") { $0.repeats = nil } },
      ],
      title: "Dishes",
      due: second,
      done: [time(10)]
    ),
    Race(
      testDescription: "Checked off before its assigner deletes it",
      actions: [
        .ben(at: 10) { ben, _ in try ben.complete("Dishes") },
        .ann(at: 20) { ann, _ in try ann.delete("Dishes") },
      ],
      title: nil
    ),
    Race(
      testDescription: "Checked off after its assigner deletes it",
      actions: [
        .ann(at: 10) { ann, _ in try ann.delete("Dishes") },
        .ben(at: 20) { ben, _ in try ben.complete("Dishes") },
      ],
      title: nil
    ),
    // One turn, done once, at the later time.
    Race(
      testDescription: "Checked off by both people, last by its assigner",
      actions: [
        .ben(at: 10) { ben, _ in try ben.complete("Dishes") },
        .ann(at: 20) { ann, _ in try ann.complete("Dishes") },
      ],
      title: "Dishes",
      due: second,
      done: [time(20)],
      completer: .owner
    ),
    Race(
      testDescription: "Checked off by both people, last by the one whose list it is on",
      actions: [
        .ann(at: 10) { ann, _ in try ann.complete("Dishes") },
        .ben(at: 20) { ben, _ in try ben.complete("Dishes") },
      ],
      title: "Dishes",
      due: second,
      done: [time(20)]
    ),
    Race(
      testDescription: "Checked off on two phones",
      actions: [
        .ben(at: 10) { ben, _ in try ben.complete("Dishes") },
        .bensOther(at: 20) { other, _ in try other.complete("Dishes") },
      ],
      title: "Dishes",
      due: second,
      done: [time(20)]
    ),
    Race(
      testDescription: "Checked off while its assigner skips this turn",
      actions: [
        .ben(at: 10) { ben, _ in try ben.complete("Dishes") },
        .ann(at: 20) { ann, _ in try ann.household.skip(ann.task("Dishes")) },
      ],
      title: "Dishes",
      due: second,
      done: [time(10)]
    ),
  ]

  @Test(arguments: races, [false, true])
  func allPhonesAgreeOnTheTurn(race: Race, isBenFirst: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      ann.time.set(-20)
      try ann.add("Dishes", to: .second, due: Due(at: Self.first)) { $0.repeats = Self.weekly }
      let dishes = try ann.task("Dishes").id
      #expect(try await server.settle(ann, ben, other) == [])
      for action in race.actions {
        let phone =
          switch action.phone {
          case .ann: ann
          case .ben: ben
          case .bensOther: other
          }
        phone.time.set(action.time)
        try action.act(phone, dishes)
      }
      let order = isBenFirst ? [other, ben, ann] : [ann, ben, other]
      #expect(try await server.settle(order[0], order[1], order[2]) == [])
      for phone in order {
        #expect(try phone.open(.second) == [race.title].compactMap(\.self))
        guard let title = race.title else { continue }
        let task = try phone.task(title)
        #expect(task.due == race.due.map(Due.init(at:)))
        #expect(task.timesDone == race.done)
        #expect(task.completedBy == race.completer)
      }
    }
  }

  // Ben's phone has the build before repeating tasks, which completes it as an ordinary one. His other
  // phone checks it off as of then, and Ann hears of it once.
  @MainActor
  @Test func anOlderBuildsCheckOffCountsOnce() async throws {
    try await withNotifiedPhones { @MainActor run throws in
      let (ann, ben) = (run.ann, run.ben)
      let updated = try TestPhone(of: .second, now: { run.clock.instant })
      defer { updated.remove() }
      updated.link.connect(ann.link.client)
      ben.link.hide([.task: [.repeats, .history, .completedBy]])
      ann.time.set(-20)
      try ann.add("Dishes", to: .second, due: Due(at: Self.first)) { draft in
        draft.repeats = Self.weekly
        draft.notifyWhenDue = false
        draft.notifyWhenDone = true
      }
      for phone in [ann, ben, updated] { #expect(await phone.sync() == .synced) }
      ben.time.set(10)
      try ben.complete("Dishes")
      #expect(try ben.task("Dishes").isCompleted)
      #expect(await ben.sync() == .synced)
      #expect(try await run.heard() == ["Ann: Ben finished a task"])

      updated.time.set(30)
      let app = updated.app(sleeper: run.clock)
      defer {
        app.setActive(false)
        app.sync.stop()
      }
      #expect(await updated.sync() == .synced)
      await checksOff("Dishes", on: updated)
      for phone in [updated, ann, ben] { #expect(await phone.sync() == .synced) }
      #expect(try await run.heard() == [])
      for phone in [ann, ben, updated] {
        #expect(try phone.open(.second) == ["Dishes"])
        #expect(try phone.task("Dishes").due == Due(at: Self.second))
      }
      #expect(try ann.task("Dishes").timesDone == [Self.time(10)])
      // The phone that checked it off doesn't say that its own person did it.
      #expect(try ann.task("Dishes").completedBy == nil)
    }
  }

  // Ben skips a turn of each kind, and then does the next. Ann hears only of what he did.
  @Test(arguments: [weekly, RepeatRule(every: 1, .done(.week), zone: "America/Los_Angeles")])
  func skippingTellsTheAssignerNothing(rule: RepeatRule) async throws {
    try await withNotifiedPhones { run in
      let (ann, ben) = (run.ann, run.ben)
      ann.time.set(-20)
      try ann.add("Dishes", to: .second, due: Due(at: Self.first)) { draft in
        draft.repeats = rule
        draft.notifyWhenDue = false
        draft.notifyWhenDone = true
      }
      for phone in [ann, ben] { #expect(await phone.sync() == .synced) }
      ben.time.set(10)
      try ben.household.skip(ben.task("Dishes"))
      #expect(try await run.server.settle(ben, ann) == [])
      #expect(try await run.heard() == [])
      for phone in [ann, ben] {
        #expect(try phone.task("Dishes").due == Due(at: Self.second))
        #expect(try phone.task("Dishes").timesDone.isEmpty)
      }

      ben.time.set(20)
      try ben.complete("Dishes")
      #expect(try await run.server.settle(ben, ann) == [])
      #expect(try await run.heard() == ["Ann: Ben finished a task"])
    }
  }

  // Ben presses Done on the notification before his phone has the task, which the app checks off once
  // it does.
  @MainActor
  @Test func doneOnAPhoneWithoutTheTaskChecksItOff() async throws {
    try await withNotifiedPhones { @MainActor run throws in
      let (ann, ben) = (run.ann, run.ben)
      let app = ben.app(sleeper: run.clock)
      defer {
        app.setActive(false)
        app.sync.stop()
      }
      ann.time.set(-20)
      try ann.add("Dishes", to: .second, due: Due(at: Self.first)) { draft in
        draft.repeats = Self.weekly
        draft.notifyWhenDone = true
      }
      #expect(await ann.sync() == .synced)
      run.clock.advance(by: .seconds(3600))
      #expect(try await run.heard() == ["Ben: Dishes, 60"])
      let (dishes, turn) = try self.reminder(of: "Dishes", in: run)

      ben.time.set(3700)
      try ben.household.perform(.done, on: dishes, turn: turn)
      #expect(await ben.sync() == .synced)
      await checksOff("Dishes", on: ben)
      #expect(try await run.server.settle(ben, ann) == [])
      #expect(try await run.heard() == ["Ann: Ben finished a task"])
      for phone in [ann, ben] {
        #expect(try phone.task("Dishes").due == Due(at: Self.second))
        #expect(try phone.task("Dishes").timesDone == [Self.time(3700)])
        #expect(try phone.task("Dishes").completedBy == .second)
      }
      // Pressed again on the notification of the turn that is done.
      try ben.household.perform(.done, on: dishes, turn: turn)
      #expect(try ben.task("Dishes").due == Due(at: Self.second))
    }
  }

  // Ann moves the turn to the day before, and Ben presses Done on its notification before his phone
  // has heard.
  @MainActor
  @Test func doneOnAPhoneThatHasNotHeardOfAnEarlierDateChecksItOff() async throws {
    try await withNotifiedPhones { @MainActor run throws in
      let (ann, ben) = (run.ann, run.ben)
      ann.time.set(-20)
      try ann.add("Dishes", to: .second, due: Due(at: Self.second)) { draft in
        draft.repeats = Self.weekly
        draft.notifyWhenDone = true
      }
      for phone in [ann, ben] { #expect(await phone.sync() == .synced) }
      ann.time.set(10)
      try ann.edit("Dishes") { $0.due = Due(at: Self.second - 24 * 3600) }
      #expect(await ann.sync() == .synced)
      let later = 3600 + 6 * 24 * 3600
      run.clock.advance(by: .seconds(later))
      #expect(try await run.heard() == ["Ben: Dishes, \(later / 60)"])
      let (dishes, turn) = try reminder(of: "Dishes", in: run)

      ben.time.set(later + 100)
      try ben.household.perform(.done, on: dishes, turn: turn)
      #expect(try await run.server.settle(ben, ann) == [])
      #expect(try await run.heard() == ["Ann: Ben finished a task"])
      for phone in [ann, ben] {
        #expect(try phone.task("Dishes").due == Due(at: Self.third))
        #expect(try phone.task("Dishes").timesDone == [Self.time(later + 100)])
      }
      #expect(
        try ben.household.store.read { db in
          try !ben.household.isCurrent(
            NotificationContent(category: .reminder, task: dishes, turn: turn),
            in: db
          )
        }
      )
    }
  }

  // Ann moves the turn to the day before, and its reminder with it, but not its start. Ben does it then,
  // puts it back on his other phone, and does it again. The next has its usual start and reminder.
  @Test func aMovedTurnStandsForItsOwnDayOnEveryPhone() async throws {
    try await withPhones { server, ann, ben, other in
      let (usual, next) = (Self.turn(due: Self.second), Self.turn(due: Self.third))
      try Self.add(usual, by: ann)
      #expect(try await server.settle(ann, ben, other) == [])
      var moved = Self.turn(due: Self.second - Self.day)
      moved.start = usual.start
      try ann.edit("Dishes") { draft in
        draft.due = moved.due
        draft.notifyAt = moved.notifyAt
      }
      let dishes = try ann.task("Dishes").id
      let actions: [(act: () throws -> Void, turn: Turn)] = [
        ({}, moved), ({ try ben.complete("Dishes") }, next),
        ({ try other.household.setCompleted(dishes, false) }, moved),
        ({ try ben.complete("Dishes") }, next),
      ]
      for phone in [ann, ben, other] { phone.time.set(6 * 24 * 3600) }
      for (act, turn) in actions {
        try act()
        #expect(try await server.settle(ann, ben, other) == [])
        for phone in [ann, ben, other] {
          #expect(try Self.dates(on: phone) == turn)
        }
      }
    }
  }

  // Ben has done the turn already when Ann, who hasn't heard, moves it to the day before. Once he does
  // it again, the next has its usual start and reminder.
  @Test func aTurnMovedAfterItWasDoneLeavesTheOtherDatesOfLaterOnes() async throws {
    try await withPhones { server, ann, ben, other in
      let (usual, next) = (Self.turn(due: Self.second), Self.turn(due: Self.third))
      try Self.add(usual, by: ann)
      #expect(try await server.settle(ann, ben, other) == [])
      ben.time.set(10)
      try ben.complete("Dishes")
      ann.time.set(20)
      let moved = Self.second - Self.day
      try ann.edit("Dishes") { $0.due = Due(at: moved) }
      #expect(try await server.settle(ann, ben, other) == [])
      ben.time.set(30)
      #expect(try ben.task("Dishes").due == Due(at: moved))
      try ben.complete("Dishes")
      #expect(try await server.settle(ann, ben, other) == [])
      for phone in [ann, ben, other] { #expect(try Self.dates(on: phone) == next) }
    }
  }

  private static let day: TimeInterval = 24 * 3600

  // One that starts three days before it is due and reminds two days before.
  private static func turn(due: Date) -> Turn {
    Turn(
      start: Due(at: due - 3 * day),
      due: Due(at: due),
      notifyAt: milliseconds(due - 2 * day)
    )
  }

  // Assigns the dishes to Ben from this turn on.
  private static func add(_ turn: Turn, by ann: TestPhone) throws {
    try ann.add("Dishes", to: .second, due: turn.due) { draft in
      draft.repeats = weekly
      draft.start = turn.start
      draft.notifyAt = turn.notifyAt
    }
  }

  // Those of the turn that a phone shows them on.
  private static func dates(on phone: TestPhone) throws -> Turn {
    let task = try phone.task("Dishes")
    return Turn(start: task.start, due: task.due, notifyAt: task.notifyAt)
  }

  // The task and turn that the notification with this title names, as a phone reads them.
  @MainActor
  private func reminder(of title: String, in run: NotifiedRun) throws -> (UUID, PushTurn) {
    let push = try #require(run.apns.received.first { $0.title == title })
    return (
      try #require(push.taskID.flatMap(UUID.init(uuidString:))),
      PushTurn(
        day: try #require(push.turn.flatMap(Day.init)),
        written: try #require(push.written)
      )
    )
  }

  // Waits until the app on this phone of Ben's has checked off a task that was completed.
  @MainActor
  private func checksOff(_ title: String, on phone: TestPhone) async {
    let model = ListModel(
      household: phone.household,
      viewer: Viewer(person: .second, names: names)
    )
    model.start()
    await until { model.list?.open.contains { $0.title == title } == true }
  }

  // The turn that nobody did passes on every phone with no edit, and checking it off goes on from
  // there.
  @Test func aMissedTurnMovesOnEveryPhone() async throws {
    try await withPhones { server, ann, ben, other in
      try ann.add("Dishes", to: .second, due: Due(at: Self.first)) { draft in
        draft.repeats = RepeatRule(
          every: 1,
          .schedule(.week([3]), missed: .move),
          zone: Self.weekly.zone
        )
      }
      #expect(try await server.settle(ann, ben, other) == [])
      let later = 8 * 24 * 3600
      for phone in [ann, ben, other] {
        phone.time.set(later)
        #expect(try phone.task("Dishes").due == Due(at: Self.second))
      }
      #expect(try await server.settle(ann, ben, other) == [])
      try ben.complete("Dishes")
      #expect(try await server.settle(ben, ann, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.task("Dishes").due == Due(at: Self.third))
        #expect(try phone.completed(.second) == ["Dishes"])
      }
    }
  }
}
