import AppSync
import AppSyncPhone
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

private let zone = "America/Los_Angeles"

// Nil for what isn't a date, which no task here is due on.
private func on(_ text: String) -> Due? { Day(text).map(Due.day) }

private func weekly(
  _ days: Set<Int>,
  every: Int = 1,
  _ missed: RepeatRule.Missed = .keep
) -> RepeatRule {
  RepeatRule(every: every, .schedule(.week(days), missed: missed), zone: zone)
}

private func afterDone(_ every: Int, _ unit: RepeatRule.Unit) -> RepeatRule {
  RepeatRule(every: every, .done(unit), zone: zone)
}

// Due on Tuesdays.
private let trash = weekly([3])

extension Household {
  // Adds a repeating task to the person's own list, due on Tuesday, December 22 unless `due` differs.
  fileprivate func addRepeating(
    _ title: String,
    _ rule: RepeatRule,
    start: Due? = nil,
    due: Due? = on("2026-12-22"),
    notifyAt: Date? = nil
  ) throws {
    var draft = TaskDraft(list: .owner)
    draft.title = title
    draft.start = start
    draft.due = due
    draft.repeats = rule
    draft.notifyAt = notifyAt?.milliseconds
    try add(draft)
  }

  fileprivate func check(_ title: String, _ completed: Bool = true) throws {
    try setCompleted(task(title).id, completed)
  }

  // A task's turn on this day, as a notification sent now names it.
  fileprivate func turn(_ day: String, of title: String) throws -> PushTurn {
    PushTurn(day: try #require(Day(day)), written: try record(title).dateWritten)
  }

  fileprivate func isCurrent(_ turn: PushTurn, of title: String) throws -> Bool {
    let content = NotificationContent(category: .reminder, task: try task(title).id, turn: turn)
    return try store.read { try isCurrent(content, in: $0) }
  }
}

// A date as a sentence goes on with it, such as "Tue, Jan 5".
private func label(_ text: String) -> String? {
  Day(text)?.start(in: losAngeles)
    .formatted(Date.FormatStyle(losAngeles).weekday(.abbreviated).month(.abbreviated).day())
}

// Repeating tasks on a phone that Alex uses. It is Friday, December 25, 2026, at noon.
struct RepeatTests {
  @Test func checkingOffMovesTheTaskAndKeepsItsPlace() throws {
    try withHousehold { household, _ in
      try household.addRepeating("Trash", trash)
      try household.add("Dishes")
      try household.check("Trash")
      #expect(try household.open(.owner) == ["Dishes", "Trash"])
      #expect(try household.completed(.owner) == ["Trash"])
      let task = try household.task("Trash")
      #expect(!task.isCompleted && task.wasDone)
      #expect(task.due == on("2026-12-29"))
      #expect(task.timesDone == [noon.milliseconds])
      let record = try household.record("Trash")
      #expect(record.latestFields == [.due, .history, .snoozedUntil, .completedAt])
      #expect(record.integer(.completedAt) == nil)
    }
  }

  // Completed shows each once, by its last time, among the ordinary ones.
  @Test func completedShowsTheLastTime() throws {
    try withHousehold { household, time in
      try household.addRepeating("Trash", trash)
      try household.add("Dishes")
      try household.check("Trash")
      time.advance(by: hour)
      try household.check("Dishes")
      #expect(try household.completed(.owner) == ["Dishes", "Trash"])
      time.advance(by: 100 * hour)
      try household.check("Trash")
      #expect(try household.completed(.owner) == ["Trash", "Dishes"])
      #expect(try household.task("Trash").datesDone == [noon + 101 * hour, noon])
      #expect(try household.task("Dishes").timesDone.isEmpty)
    }
  }

  // The trash wasn't taken out on December 22 or 29. It is the 29th.
  @Test(
    arguments: [
      (.keep, "2026-12-22", 1, "2027-01-05"), (.move, "2026-12-29", 1, "2027-01-05"),
      (.every, "2026-12-22", 2, "2026-12-29"),
    ] as [(RepeatRule.Missed, String, Int, String)]
  )
  func aMissedTurn(missed: RepeatRule.Missed, due: String, count: Int, next: String) throws {
    try withHousehold { household, time in
      try household.addRepeating("Trash", weekly([3], missed))
      time.advance(by: 4 * 24 * hour)
      let task = try household.task("Trash")
      #expect(task.due == on(due))
      #expect(task.countToDo == count)
      #expect(try household.store.read(household.dueCount) == 1)
      try household.check("Trash")
      #expect(try household.task("Trash").due == on(next))
      #expect(try household.task("Trash").countToDo == 1)

      try household.check("Trash", false)
      #expect(try household.task("Trash").due == on(due))
      #expect(try household.task("Trash").countToDo == count)
    }
  }

  // A task with a start to come waits in Upcoming, and then comes back on top.
  @Test func aTurnThatStartsLaterWaitsInUpcoming() throws {
    try withHousehold { household, time in
      let tree = afterDone(1, .week)
      try household.addRepeating(
        "Trees",
        tree,
        start: on("2026-12-23"),
        due: on("2026-12-25"),
        notifyAt: noon + hour
      )
      try household.add("Dishes")
      let place = try household.record("Trees").string(.position)
      try household.check("Trees")
      #expect(try household.upcoming(.owner) == ["Trees"])
      let next = try household.task("Trees")
      #expect(next.start == on("2026-12-30") && next.due == on("2027-01-01"))
      #expect(next.notifyAt == (noon + (7 * 24 + 1) * hour).milliseconds)

      // Put back, it is where it was.
      try household.check("Trees", false)
      #expect(try household.open(.owner) == ["Dishes", "Trees"])
      #expect(try household.completed(.owner).isEmpty)
      let record = try household.record("Trees")
      #expect(record.string(.position) == place)
      #expect(try household.task("Trees").start == on("2026-12-23"))
      #expect(record.integer(.notifyAt) == (noon + hour).milliseconds)

      try household.check("Trees")
      time.advance(by: 5 * 24 * hour)
      #expect(try household.open(.owner) == ["Trees", "Dishes"])
    }
  }

  // A mistaken tap, then a second, each undone.
  @Test func puttingBackUndoesTheLastTimes() throws {
    try withHousehold { household, _ in
      try household.addRepeating("Trash", weekly([3], .every))
      try household.check("Trash")
      try household.check("Trash")
      #expect(try household.task("Trash").due == on("2027-01-05"))
      try household.check("Trash", false)
      #expect(try household.task("Trash").due == on("2026-12-29"))
      #expect(try household.task("Trash").timesDone.count == 1)
      try household.check("Trash", false)
      #expect(try household.task("Trash").due == on("2026-12-22"))
      // With nothing more to put back.
      let before = try household.record("Trash")
      try household.check("Trash", false)
      #expect(try household.record("Trash") == before)
    }
  }

  @Test func deletingOneTurnAddsNoTime() throws {
    try withHousehold { household, _ in
      try household.addRepeating("Trash", trash)
      let task = try household.task("Trash")
      #expect(household.nextDay(of: task) == "Tue, Dec 29")
      try household.deleteTurn(task.id)
      #expect(try household.task("Trash").due == on("2026-12-29"))
      #expect(try household.completed(.owner).isEmpty)
      try household.delete(task.id)
      #expect(try household.open(.owner).isEmpty)

      try household.addRepeating("Water", afterDone(1, .day))
      #expect(try household.nextDay(of: household.task("Water")) == "tomorrow")
      try household.addRepeating("Trees", afterDone(3, .year))
      #expect(try household.nextDay(of: household.task("Trees")) == "Tue, Dec 25, 2029")
      try household.add("Dishes")
      #expect(try household.nextDay(of: household.task("Dishes")) == nil)
    }
  }

  // Alex can withdraw one turn of a task on Sam's list, but not check it off, and can do neither with
  // one of Sam's own.
  @Test func onlyWhoMayDoesEither() throws {
    try withHousehold { household, _ in
      let values: [FieldName: FieldValue] = [
        .due: .string("2026-12-22"), .repeats: trash.value,
      ]
      try household.receiveSams(
        "Assigned",
        values.merging([.assignedBy: .id(Person.owner.id)]) { $1 }
      )
      try household.receiveSams("Own", values)
      let (assigned, own) = (try household.task("Assigned").id, try household.task("Own").id)
      #expect(throws: Household.Failure.notAllowed) { try household.setCompleted(assigned, true) }
      #expect(throws: Household.Failure.notAllowed) { try household.deleteTurn(own) }
      try household.deleteTurn(assigned)
      #expect(try household.task("Assigned").due == on("2026-12-29"))
    }
  }

  // Assigning a task takes its repeat and history along, and turning Repeat off leaves the history.
  @Test func theHistoryStaysWithTheTask() throws {
    try withHousehold { household, _ in
      try household.addRepeating("Trash", trash)
      try household.check("Trash")
      try household.edit("Trash") { $0.list = .second }
      let assigned = try household.task("Trash")
      #expect(assigned.list == .second && assigned.repeats == trash)
      #expect(assigned.timesDone.count == 1)
      #expect(try household.completed(.second) == ["Trash"])
      try household.edit("Trash") { $0.repeats = nil }
      let record = try household.record("Trash")
      #expect(record.latestFields == [.repeats])
      #expect(try household.task("Trash").timesDone.count == 1)
      #expect(try household.completed(.second).isEmpty)
      #expect(try household.open(.second) == ["Trash"])
    }
  }

  // The form shows the date that a missed turn moved to, which nothing has written, so an edit to one
  // date writes the others with it.
  @Test func anEditToAMovedTurnWritesItsDates() throws {
    try withHousehold { household, time in
      try household.addRepeating(
        "Trash",
        weekly([3], .move),
        start: on("2026-12-21"),
        notifyAt: noon - 72 * hour
      )
      time.advance(by: 4 * 24 * hour)
      try household.edit("Trash") { $0.note = "And recycling" }
      #expect(try household.record("Trash").latestFields == [.note])
      try household.edit("Trash") { $0.due = on("2026-12-31") }
      let record = try household.record("Trash")
      #expect(record.value(.start) == .string("2026-12-28"))
      #expect(record.value(.due) == .string("2026-12-31"))
      #expect(record.integer(.notifyAt) == (noon + 96 * hour).milliseconds)
      // Only that turn moved.
      try household.check("Trash")
      #expect(try household.task("Trash").due == on("2027-01-05"))
    }
  }

  // Trash of Tuesday, December 29, and a chore of every 2 weeks, of Friday, December 25, each done on
  // the day that its turn was moved to. The next one comes after the day it was moved from too.
  @Test(
    arguments: [
      (weekly([3]), "2026-12-29", "2026-12-28", "2027-01-05"),
      (weekly([3], .move), "2026-12-29", "2026-12-28", "2027-01-05"),
      (weekly([3], .every), "2026-12-29", "2026-12-28", "2027-01-05"),
      (weekly([3]), "2026-12-29", "2026-12-31", "2027-01-05"),
      (weekly([3], .move), "2026-12-29", "2026-12-31", "2027-01-05"),
      (weekly([3], .every), "2026-12-29", "2026-12-31", "2027-01-05"),
      (weekly([6], every: 2), "2026-12-25", "2026-12-28", "2027-01-08"),
      (weekly([6], every: 2, .move), "2026-12-25", "2026-12-28", "2027-01-08"),
      (weekly([6], every: 2, .every), "2026-12-25", "2026-12-28", "2027-01-08"),
    ]
  )
  func aMovedTurnStandsForItsOwnDay(
    rule: RepeatRule,
    from: String,
    to: String,
    next: String
  ) throws {
    try withHousehold { household, time in
      try household.addRepeating("Trash", rule, due: on(from))
      try household.edit("Trash") { $0.due = on(to) }
      let day = try #require(Day(to))
      time.advance(by: day.start(in: losAngeles).timeIntervalSince(noon) + 9 * hour)
      #expect(try household.nextDay(of: household.task("Trash")) == label(next))
      // Put back, it is moved again.
      for _ in 1...2 {
        try household.check("Trash")
        #expect(try household.task("Trash").due == on(next))
        try household.check("Trash", false)
        #expect(try household.task("Trash").due == on(to))
      }
      try household.deleteTurn(household.task("Trash").id)
      #expect(try household.task("Trash").due == on(next))
    }
  }

  // Nobody did it on Monday, and on Tuesday, the day it was moved from, there is still only that one.
  @Test(arguments: RepeatRule.Missed.allCases)
  func theDayATurnWasMovedFromBringsNoOther(missed: RepeatRule.Missed) throws {
    try withHousehold { household, time in
      try household.addRepeating("Trash", weekly([3], missed), due: on("2026-12-29"))
      try household.edit("Trash") { $0.due = on("2026-12-28") }
      time.advance(by: 4 * 24 * hour)
      let task = try household.task("Trash")
      #expect(task.due == on("2026-12-28") && task.countToDo == 1)
      try household.check("Trash")
      #expect(try household.task("Trash").due == on("2027-01-05"))
    }
  }

  // Each new date takes along the day that the turn stands for, until the turn is back on it.
  @Test func aMovedTurnsDayGoesWithItsDate() throws {
    try withHousehold { household, _ in
      try household.addRepeating("Trash", trash, start: on("2026-12-27"), due: on("2026-12-29"))
      func expect(_ fields: Set<FieldName>, movedFrom: String?) throws {
        #expect(try household.record("Trash").latestFields == fields)
        #expect(try household.task("Trash").movedFrom?.text == movedFrom)
      }
      let dated: Set<FieldName> = [.due, .movedFrom, .snoozedUntil]
      try household.edit("Trash") { $0.due = on("2026-12-28") }
      try expect(dated, movedFrom: "2026-12-29")
      try household.edit("Trash") { $0.start = on("2026-12-26") }
      try expect([.start, .position, .snoozedUntil], movedFrom: "2026-12-29")
      try household.edit("Trash") { $0.due = on("2026-12-30") }
      try expect(dated, movedFrom: "2026-12-29")
      try household.edit("Trash") { $0.due = on("2026-12-29") }
      try expect(dated, movedFrom: nil)
      // With no due date, it is on the day it starts.
      try household.edit("Trash") { $0.due = nil }
      try expect(dated, movedFrom: "2026-12-29")
      #expect(try household.nextDay(of: household.task("Trash")) == "Tue, Jan 5")
      try household.edit("Trash") { $0.repeats = nil }
      try expect([.repeats, .movedFrom], movedFrom: nil)
      #expect(try household.record("Trash").value(.movedFrom) == .null)
    }
  }

  // An older build, or Done on a phone without the task, completes it as an ordinary one.
  @Test func aCompletedRepeatingTaskIsCheckedOffAsOfThen() throws {
    try withHousehold { household, time in
      let values: [FieldName: FieldValue] = [
        .due: .string("2026-12-22"), .repeats: weekly([3], .every).value,
        .completedAt: .integer((noon - hour).milliseconds),
      ]
      try household.receiveAssigned("Trash", values)
      // Its person's phone does this, not Alex's.
      try household.receiveSams("Vacuum", values)
      // This one isn't all there yet.
      let id = UUID()
      try household.perform(.done, on: id)
      #expect(try household.completed(.owner) == ["Trash"])
      time.advance(by: hour)
      try household.checkOffCompletedRepeats()
      let task = try household.task("Trash")
      #expect(!task.isCompleted && task.due == on("2026-12-29"))
      #expect(task.timesDone == [(noon - hour).milliseconds])
      #expect(try household.task("Vacuum").isCompleted)
      #expect(try household.store.read(Household.completedRepeats).isEmpty)
    }
  }

  // A rule from a newer build, or none, leaves a task that is done once.
  @Test func aRuleThePhoneCannotReadIsNone() throws {
    try withHousehold { household, _ in
      try household.receiveAssigned("Trash", [.repeats: .object(["from": .string("moon")])])
      try household.check("Trash")
      #expect(try household.task("Trash").isCompleted)
      try household.checkOffCompletedRepeats()
      #expect(try household.task("Trash").isCompleted)
    }
  }

  @Test func aButtonActsOnTheTurnItIsAbout() throws {
    try withHousehold { household, _ in
      try household.addRepeating("Trash", trash)
      let task = try household.task("Trash").id
      let first = try household.turn("2026-12-22", of: "Trash")
      let second = try household.turn("2026-12-29", of: "Trash")
      func isCurrent(_ turn: PushTurn) throws -> Bool {
        try household.isCurrent(turn, of: "Trash")
      }
      #expect(try isCurrent(first) && isCurrent(second))
      try household.perform(.done, on: task, turn: first)
      #expect(try household.task("Trash").due == on("2026-12-29"))
      #expect(try !isCurrent(first) && isCurrent(second))
      // Pressed again, or on what another phone did first, it leaves the next one alone.
      let before = try household.record("Trash")
      for action in NotificationAction.allCases {
        try household.perform(action, on: task, turn: first)
      }
      #expect(try household.record("Trash") == before)
      try household.perform(.inAnHour, on: task, turn: second)
      #expect(try household.record("Trash").latestFields == [.snoozedUntil])
      // Pressed on another day, before this phone could open what it holds.
      try household.perform(.done, on: task, turn: second, at: noon + 200 * hour)
      #expect(try household.task("Trash").due == on("2027-01-05"))
      #expect(try household.task("Trash").timesDone.last == (noon + 200 * hour).milliseconds)
    }
  }

  // The time alone moved the task on from a turn that nobody did.
  @Test func aButtonOnATurnThatMadeWayDoesNothing() throws {
    try withHousehold { household, time in
      try household.addRepeating("Trash", weekly([3], .move))
      let task = try household.task("Trash").id
      let first = try household.turn("2026-12-22", of: "Trash")
      #expect(try household.isCurrent(first, of: "Trash"))
      time.advance(by: 4 * 24 * hour)
      #expect(try !household.isCurrent(first, of: "Trash"))
      let before = try household.record("Trash")
      try household.perform(.done, on: task, turn: first)
      #expect(try household.record("Trash") == before)
      // Pressed before then, it is done, though the phone could write that only now.
      try household.perform(.done, on: task, turn: first, at: noon)
      #expect(try household.task("Trash").timesDone == [noon.milliseconds])
      #expect(try household.task("Trash").due == on("2026-12-29"))
    }
  }

  // The reminder of Tuesday's turn comes on Monday evening, while the missed one is still on the list.
  @Test(
    arguments: [(.keep, "2027-01-05"), (.move, "2027-01-05"), (.every, "2026-12-29")]
      as [(RepeatRule.Missed, String)]
  )
  func aButtonOnTheNextTurnGoesPastAMissedOne(missed: RepeatRule.Missed, next: String) throws {
    try withHousehold { household, time in
      try household.addRepeating("Trash", weekly([3], missed))
      let task = try household.task("Trash").id
      let second = try household.turn("2026-12-29", of: "Trash")
      time.advance(by: 80 * hour)
      #expect(try household.isCurrent(second, of: "Trash"))
      try household.perform(.done, on: task, turn: second)
      #expect(try household.task("Trash").due == on(next))
      #expect(try household.task("Trash").timesDone.count == 1)
      // Pressed again, it leaves the one after alone.
      if missed != .every { #expect(try !household.isCurrent(second, of: "Trash")) }
      try household.check("Trash", false)
      #expect(try household.task("Trash").due == on("2026-12-22"))
    }
  }

  // Sam moved the date from Tuesday to the Sunday before, which this phone hasn't heard of.
  @Test func aButtonOnAnEarlierDateThanThePhoneKnowsWorks() throws {
    try withHousehold { household, time in
      try household.receiveAssigned(
        "Trash",
        [.due: .string("2026-12-29"), .repeats: trash.value]
      )
      let task = try household.task("Trash").id
      let sunday = PushTurn(day: try #require(Day("2026-12-27")), written: noon.milliseconds)
      time.advance(by: 48 * hour)
      #expect(try household.isCurrent(sunday, of: "Trash"))
      try household.perform(.done, on: task, turn: sunday)
      #expect(try household.task("Trash").timesDone == [(noon + 48 * hour).milliseconds])
      #expect(try household.task("Trash").due == on("2027-01-05"))
      // Pressed again, it leaves the next one alone.
      try household.perform(.done, on: task, turn: sunday)
      #expect(try household.task("Trash").timesDone.count == 1)
    }
  }

  // Done early, a task that counts from then is next due sooner than it was, or on the same day.
  @Test(arguments: [(3, "2026-12-28"), (11, "2027-01-05")])
  func aButtonOnATurnDoneEarlyDoesNothing(every: Int, next: String) throws {
    try withHousehold { household, time in
      try household.addRepeating("Water", afterDone(every, .day), due: on("2027-01-05"))
      let first = try household.turn("2027-01-05", of: "Water")
      #expect(try household.isCurrent(first, of: "Water"))
      time.advance(by: hour)
      try household.check("Water")
      #expect(try household.task("Water").due == on(next))
      #expect(try !household.isCurrent(first, of: "Water"))
      #expect(try household.isCurrent(household.turn(next, of: "Water"), of: "Water"))
      let before = try household.record("Water")
      try household.perform(.done, on: before.id, turn: first)
      #expect(try household.record("Water") == before)
    }
  }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct RepeatModelTests {
  // The time alone moves a missed turn, or adds the next to it.
  @Test func theListFollowsTheTurnsWhileTheAppIsOpen() async throws {
    let time = FakeTime()
    let household = try syncingHousehold(of: .owner, at: time)
    try household.addRepeating("Trash", weekly([3], .move))
    try household.addRepeating("Vacuum", weekly([4], .every), due: on("2026-12-23"))
    let sleeper = ManualSleeper()
    let model = ListModel(
      household: household,
      viewer: Viewer(person: .owner, names: testNames),
      sleeper: sleeper
    )
    model.start()
    let trash = try #require(model.list?.open.last)
    #expect(model.due(trash) == "Tue, Dec 22" && model.isOverdue(trash))
    await sleeper.sleeps(for: .seconds(84 * hour))
    time.advance(by: 84 * hour)
    sleeper.wake()
    await until { model.list?.open.last.flatMap(model.due) == "Today" }
    await sleeper.sleeps(for: .seconds(24 * hour))
    time.advance(by: 24 * hour)
    sleeper.wake()
    await until { model.list?.open.first?.countLabel == "2 to do" }
  }

  @Test func checksOffWhatSomethingElseCompleted() async throws {
    try await withApp(of: .owner) { app in
      try app.household.receiveAssigned(
        "Trash",
        [
          .due: .string("2026-12-22"), .repeats: trash.value,
          .completedAt: .integer(noon.milliseconds),
        ]
      )
      let model = ListModel(
        household: app.household,
        viewer: Viewer(person: .owner, names: testNames)
      )
      model.start()
      await until { model.list?.open.first?.due == on("2026-12-29") }
      #expect(model.list?.completed.map(\.timesDoneLabel) == ["Done 1 time"])
    }
  }

  @Test func theListSaysHowATaskRepeats() throws {
    try withHousehold { household, _ in
      try household.addRepeating("Trash", trash)
      try household.check("Trash")
      let model = ListModel(
        household: household,
        viewer: Viewer(person: .owner, names: testNames)
      )
      model.start()
      let task = try #require(model.list?.completed.first)
      #expect(task.timesDoneLabel == "Done 1 time" && task.countLabel == nil)
      #expect(model.lastDone(task) == "Today")
      #expect(model.repeats(task) == "Due every Tuesday.")
      #expect(model.nextDay(of: task) == "Tue, Jan 5")
      model.deleteTurn(task)
      #expect(model.failure == nil)
      #expect(try household.task("Trash").due == on("2027-01-05"))
    }
  }
}

// The form's Repeat section.
@MainActor
struct RepeatFormTests {
  @Test func repeatingATaskWithNoDateGivesItOne() throws {
    try withHousehold { household, _ in
      let form = form(household)
      #expect(form.repeats == .never && form.repeatSummary == nil)
      form.repeats = .onSchedule
      #expect(form.draft.due == on("2026-12-25"))
      #expect(form.draft.repeats == weekly([6]))
      #expect(form.repeatSummary == "Due every Friday.")
      // Without a date there is nothing to repeat, and the next one sets its own day.
      form.hasDueDate = false
      #expect(form.repeats == .never && form.draft.repeats == nil)
      form.hasStartDate = true
      form.repeats = .onSchedule
      #expect(form.draft.due == nil && form.draft.repeats == weekly([7]))
      #expect(form.repeatSummary == "Starts every Saturday.")
      form.hasDueDate = true
      form.hasStartDate = false
      #expect(form.repeats == .onSchedule)
    }
  }

  // The first picked day on or after the date the person chose, whichever they pick in between.
  @Test func pickingDaysMovesTheDate() throws {
    try withHousehold { household, _ in
      let form = form(household)
      form.hasDueDate = true
      form.hasStartDate = true
      form.startDate = noon - 48 * hour
      form.hasNotifyTime = true
      form.repeats = .onSchedule
      form.toggle(weekday: 3)
      #expect(form.draft.due == on("2026-12-25"))
      form.toggle(weekday: 6)
      #expect(form.draft.due == on("2026-12-29") && form.draft.start == on("2026-12-27"))
      #expect(form.notifyTime == noon + 97 * hour)
      // The last one stays.
      form.toggle(weekday: 3)
      #expect(form.isPicked(weekday: 3) && !form.isPicked(weekday: 6))
      form.toggle(weekday: 7)
      #expect(form.draft.due == on("2026-12-26"))
      form.toggle(weekday: 6)
      #expect(form.draft.due == on("2026-12-25") && form.draft.start == on("2026-12-23"))

      // A date chosen by hand moves only this turn.
      form.dueDate = noon + 24 * hour * 5
      #expect(form.draft.repeats == weekly([3, 6, 7]))
      #expect(form.draft.due == on("2026-12-30"))
      form.toggle(weekday: 3)
      #expect(form.draft.due == on("2027-01-01"))
    }
  }

  @Test func eachUnitStartsOnTheTasksDate() throws {
    try withHousehold { household, _ in
      let form = form(household)
      form.hasDueDate = true
      form.repeats = .onSchedule
      form.missed = .every
      form.repeatUnit = .month
      form.repeatEvery = 2
      #expect(form.isPicked(monthDay: 25) && form.repeatInterval == "2 months")
      form.toggle(monthDay: RepeatRule.Days.lastDay)
      form.toggle(monthDay: 25)
      #expect(form.repeatSummary == "Due every 2 months on the last day.")
      #expect(form.draft.due == on("2026-12-31"))
      form.repeatUnit = .year
      #expect(form.yearDays.map(form.label) == ["Dec 25"])
      #expect(form.draft.due == on("2026-12-25"))
      #expect(form.yearDate == noon - 12 * hour)
      form.add(yearDate: noon - 24 * hour * 30)
      #expect(form.yearDays.map(form.label) == ["Nov 25", "Dec 25"])
      for date in form.yearDays { form.remove(date) }
      #expect(form.yearDays.map(form.label) == ["Dec 25"])
      form.repeatUnit = .day
      #expect(form.repeatDays == .any && form.missed == .every)
      #expect(form.repeatSummary == "Due every 2 days.")

      form.repeats = .afterDone
      form.repeatUnit = .year
      form.repeatEvery = 3
      #expect(form.draft.repeats == afterDone(3, .year))
      form.repeats = .never
      form.repeats = .onSchedule
      #expect(form.repeatSummary == "Due every 2 days." && form.missed == .every)
      form.repeats = .afterDone
      #expect(form.draft.repeats == afterDone(3, .year))
    }
  }

  @Test func savesTheRuleAndDeletesATurn() throws {
    try withHousehold { household, _ in
      let new = form(household)
      new.draft.title = "Trash"
      new.repeats = .onSchedule
      new.save()
      #expect(new.failure == nil)
      let saved = try household.task("Trash")
      #expect(saved.repeats == weekly([6]))
      let edited = form(household, saved)
      #expect(edited.repeats == .onSchedule && !edited.hasChanges)
      edited.missed = .move
      edited.save()
      #expect(try household.record("Trash").latestFields == [.repeats])
      try household.check("Trash")

      let again = form(household, try household.task("Trash"))
      #expect(again.task?.datesDone == [noon] && again.nextDay == "Fri, Jan 8")
      again.deleteTurn()
      #expect(again.failure == nil)
      #expect(try household.task("Trash").due == on("2027-01-08"))
    }
  }

  // The day that the schedule gave the task in the form is the one that a date chosen after it stands
  // for.
  @Test func aNewTasksFirstTurnCanBeMoved() throws {
    try withHousehold { household, time in
      let new = form(household)
      new.draft.title = "Trash"
      new.repeats = .onSchedule
      new.toggle(weekday: 3)
      new.toggle(weekday: 6)
      #expect(new.draft.due == on("2026-12-29"))
      new.dueDate = noon + 72 * hour
      new.save()
      time.advance(by: 72 * hour)
      try household.check("Trash")
      #expect(try household.task("Trash").due == on("2027-01-05"))
    }
  }

  // A date chosen while the form is off the schedule moves the turn as one chosen on it does. Trash is
  // moved to the day before, and from there to the day after.
  @Test(arguments: [TaskFormModel.Repeats.never, .afterDone])
  func comingBackToAScheduleKeepsTheTurnsDay(from other: TaskFormModel.Repeats) throws {
    try withHousehold { household, _ in
      try household.addRepeating("Trash", weekly([3]), due: on("2026-12-29"))
      for (days, date) in [(3, "2026-12-28"), (5, "2026-12-30")] {
        let form = form(household, try household.task("Trash"))
        form.repeats = other
        form.dueDate = noon + Double(days) * 24 * hour
        form.repeats = .onSchedule
        form.save()
        let task = try household.task("Trash")
        #expect(task.due == on(date) && task.repeats == weekly([3]))
        #expect(task.movedFrom?.text == "2026-12-29")
        #expect(household.nextDay(of: task) == label("2027-01-05"))
      }
    }
  }

  // Every 2 weeks from the date that the person chose, which is one of the schedule's days, whether
  // they set the date or the schedule first.
  @Test(arguments: [false, true])
  func aScheduleBeginsAtItsDate(isDateFirst: Bool) throws {
    try withHousehold { household, _ in
      let new = form(household)
      new.draft.title = "Trash"
      new.repeats = .onSchedule
      new.save()
      let edited = form(household, try household.task("Trash"))
      if isDateFirst { edited.dueDate = noon + 7 * 24 * hour }
      edited.repeatEvery = 2
      if !isDateFirst { edited.dueDate = noon + 7 * 24 * hour }
      edited.save()
      #expect(try household.task("Trash").due == on("2027-01-01"))
      try household.check("Trash")
      #expect(try household.task("Trash").due == on("2027-01-15"))
    }
  }

  @Test(
    arguments: [
      (weekly([3, 6]), "Due every Tuesday and Friday."),
      (weekly([1, 3, 6], every: 2), "Due every 2 weeks on Sunday, Tuesday, and Friday."),
      (schedule(.any), "Due every day."),
      (schedule(.month([1, 32])), "Due on the 1st and the last day of every month."),
      (
        schedule(.month([2, 3, 11, 13, 21, 24]), every: 6),
        "Due every 6 months on the 2nd, the 3rd, the 11th, the 13th, the 21st, and the 24th."
      ),
      (schedule(dates("10-15", "04-15")), "Due every April 15 and October 15."),
      (schedule(dates("02-29"), every: 4), "Due every 4 years on February 29."),
      (afterDone(1, .month), "Due 1 month after it's checked off."),
      (afterDone(3, .year), "Due 3 years after it's checked off."),
    ]
  )
  func theSummarySaysWhatTheRuleComesTo(rule: RepeatRule, summary: String) {
    #expect(rule.summary(of: Turn(due: on("2026-12-25")), in: losAngeles) == summary)
  }

  @Test(
    arguments: [
      ("2026-12-11", "2026-12-25", "Due every day. Starts 14 days before."),
      ("2026-12-24", "2026-12-25", "Due every day. Starts 1 day before."),
      ("2026-12-25", "2026-12-25", "Due every day. Starts the same day."),
      ("2026-12-25", nil, "Starts every day."),
    ]
  )
  func theSummarySaysWhenItStarts(start: String, due: String?, summary: String) {
    let turn = Turn(start: on(start), due: due.flatMap(on))
    #expect(Self.schedule(.any).summary(of: turn, in: losAngeles) == summary)
  }

  private nonisolated static func dates(_ texts: String...) -> RepeatRule.Days {
    .year(Set(texts.compactMap { Day("2028-\($0)").map(YearDay.init) }))
  }

  private nonisolated static func schedule(
    _ days: RepeatRule.Days,
    every: Int = 1
  ) -> RepeatRule {
    RepeatRule(every: every, .schedule(days, missed: .keep), zone: zone)
  }

  private func form(_ household: Household, _ task: TaskItem? = nil) -> TaskFormModel {
    TaskFormModel(
      household: household,
      viewer: Viewer(person: .owner, names: testNames),
      task: task,
      list: .owner
    ) {}
  }
}
