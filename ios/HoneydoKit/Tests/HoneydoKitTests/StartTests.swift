import AppSync
import AppSyncPhone
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

// Tasks that wait in Upcoming until they start, on a phone that Alex uses.
struct StartTests {
  @Test func aTaskComesOntoTheListOnTopWhenItStarts() throws {
    try withHousehold { household, time in
      try household.add("Trip", start: try day("2026-12-26"))
      try household.add("Shelves", start: Due(at: noon + 2 * hour))
      try household.add("Seeds", start: try day("2026-12-25"))
      try household.add("Registration", due: try day("2027-11-01"))
      #expect(try household.open(.owner) == ["Registration", "Seeds"])
      #expect(try household.upcoming(.owner) == ["Shelves", "Trip"])

      time.advance(by: 2 * hour - 1)
      try household.add("Dishes")
      #expect(try household.open(.owner) == ["Dishes", "Registration", "Seeds"])
      time.advance(by: 1)
      #expect(try household.open(.owner) == ["Shelves", "Dishes", "Registration", "Seeds"])
      try household.add("Taxes")

      // Midnight, where the phone is.
      time.advance(by: 10 * hour - 1)
      #expect(try household.upcoming(.owner) == ["Trip"])
      time.advance(by: 1)
      #expect(try household.upcoming(.owner).isEmpty)
      #expect(
        try household.open(.owner)
          == ["Trip", "Taxes", "Shelves", "Dishes", "Registration", "Seeds"]
      )
    }
  }

  // Those that start together keep the order in which they then come onto the list.
  @Test func tasksThatStartTogetherKeepTheirOrder() throws {
    try withHousehold { household, time in
      for title in ["One", "Two", "Three"] {
        try household.add(title, start: try day("2026-12-26"))
      }
      try household.add("Four", start: Due(at: noon + 12 * hour))
      let waiting = try household.upcoming(.owner)
      #expect(waiting.count == 4)
      time.advance(by: 12 * hour)
      #expect(try household.open(.owner) == waiting)
    }
  }

  // Its place changes only as it leaves the list, comes onto it, or is to start at another time.
  @Test func changingTheStartWritesAPlaceOnlyWhenTheTaskWaits() throws {
    try withHousehold { household, time in
      let (yesterday, sunday) = (try day("2026-12-24"), try day("2026-12-27"))
      try household.add("Shelves")
      try household.add("Dishes")
      try household.edit("Shelves") { $0.start = Due(at: noon + 2 * hour) }
      let moved: Set<FieldName> = [.start, .position, .snoozedUntil, .notifyWhenStarts]
      #expect(try household.record("Shelves").latestFields == moved)
      #expect(try household.upcoming(.owner) == ["Shelves"])

      time.advance(by: 60)
      try household.edit("Shelves") { $0.start = sunday }
      #expect(
        try household.record("Shelves").latestFields == [.start, .position, .snoozedUntil]
      )
      try household.edit("Shelves") { $0.title = "Hang shelves" }
      #expect(try household.record("Hang shelves").latestFields == [.title])

      // Without its start, or with one that has passed, it goes on top at once.
      try household.edit("Hang shelves") { $0.start = nil }
      #expect(try household.open(.owner) == ["Hang shelves", "Dishes"])
      try household.edit("Dishes") { $0.start = yesterday }
      #expect(try household.record("Dishes").latestFields == [.start, .snoozedUntil])
      #expect(try household.open(.owner) == ["Hang shelves", "Dishes"])
      try household.edit("Dishes") { $0.start = Due(at: noon + hour) }
      try household.edit("Dishes") { $0.start = Due(at: noon) }
      #expect(try household.open(.owner) == ["Dishes", "Hang shelves"])
    }
  }

  @Test func draggingAndSortingLeaveATaskThatWaits() throws {
    try withHousehold { household, time in
      let tomorrow = try day("2026-12-26")
      try household.add("Shelves", start: tomorrow, due: tomorrow)
      try household.add("Dishes")
      try household.add("Taxes", due: try day("2026-12-31"))
      try household.add("Trash")
      let shelves = try household.record("Shelves")
      try household.sortByDue()
      #expect(try household.open(.owner) == ["Taxes", "Trash", "Dishes"])
      try household.move(household.task("Dishes").id, before: household.task("Taxes").id)
      #expect(try household.open(.owner) == ["Dishes", "Taxes", "Trash"])
      try household.move(shelves.id, before: household.task("Dishes").id)
      #expect(try household.record("Shelves") == shelves)

      time.advance(by: 12 * hour)
      #expect(try household.open(.owner) == ["Shelves", "Dishes", "Taxes", "Trash"])
      try household.sortByDue()
      #expect(try household.open(.owner) == ["Shelves", "Taxes", "Dishes", "Trash"])
    }
  }

  @Test func aTaskCompletedWhileItWaitsReturnsThere() throws {
    try withHousehold { household, time in
      try household.add("Shelves", start: Due(at: noon + 2 * hour))
      let id = try household.task("Shelves").id
      try household.setCompleted(id, true)
      #expect(try household.upcoming(.owner).isEmpty)
      #expect(try household.completed(.owner) == ["Shelves"])
      try household.setCompleted(id, false)
      #expect(try household.upcoming(.owner) == ["Shelves"])

      try household.setCompleted(id, true)
      time.advance(by: hour)
      try household.add("Dishes")
      time.advance(by: 2 * hour)
      try household.add("Trash")
      try household.setCompleted(id, false)
      #expect(try household.open(.owner) == ["Trash", "Shelves", "Dishes"])
    }
  }

  @Test func assigningATaskPutsItInTheOtherPersonsUpcoming() throws {
    try withHousehold { household, time in
      let tomorrow = try day("2026-12-26")
      try household.add("Shelves", start: Due(at: noon + 2 * hour))
      try household.edit("Shelves") { $0.notifyWhenStarts = true }
      #expect(try household.record("Shelves").latestFields == [.notifyWhenStarts])
      try household.edit("Shelves") { $0.list = .second }
      #expect(try household.upcoming(.second) == ["Shelves"])
      #expect(try household.record("Shelves").bool(.notifyWhenStarts))
      try household.add("Trip", to: .second, start: tomorrow)
      time.advance(by: hour)
      try household.add("Dishes", to: .second)
      time.advance(by: hour)
      #expect(try household.open(.second) == ["Shelves", "Dishes"])
      #expect(try household.upcoming(.second) == ["Trip"])

      try household.receiveAssigned(
        "Seeds",
        [.start: .integer(milliseconds(noon + 24 * hour)), .notifyWhenStarts: .bool(true)]
      )
      #expect(try household.upcoming(.owner) == ["Seeds"])
      try household.edit("Seeds") { $0.list = .second }
      #expect(try household.upcoming(.second) == ["Trip", "Seeds"])
      #expect(try !household.record("Seeds").bool(.notifyWhenStarts))
    }
  }

  // The switch says nothing without a start time, and starts off with each new one.
  @Test func theSwitchNeedsAStartTime() throws {
    try withHousehold { household, _ in
      let tomorrow = try day("2026-12-26")
      var draft = TaskDraft(list: .owner)
      draft.title = "Shelves"
      draft.start = Due(at: noon + hour)
      #expect(!draft.notifyWhenStarts)
      draft.notifyWhenStarts = true
      try household.add(draft)
      let added: Set<FieldName> = [.title, .list, .position, .start, .notifyWhenStarts]
      #expect(try household.record("Shelves").latestFields == added)

      // Another time leaves the switch as it is, and a date alone turns it off.
      try household.edit("Shelves") { $0.start = Due(at: noon + 2 * hour) }
      #expect(try household.record("Shelves").bool(.notifyWhenStarts))
      try household.edit("Shelves") {
        $0.start = tomorrow
        #expect(!$0.notifyWhenStarts)
      }
      try household.edit("Shelves") { $0.start = Due(at: noon + hour) }
      #expect(try !household.record("Shelves").bool(.notifyWhenStarts))
    }
  }
}

// The start date and time in the form.
@MainActor
struct StartFormTests {
  @Test func aStartDateBeginsTomorrowAndATimeAtNine() throws {
    try withHousehold { household, _ in
      let form = form(household)
      #expect(!form.hasStartDate && !form.hasStartTime)
      form.hasStartDate = true
      let tomorrow = try day("2026-12-26")
      #expect(form.draft.start == tomorrow)
      form.hasStartTime = true
      #expect(form.draft.start == Due(at: noon + 21 * hour))
      #expect(!form.draft.notifyWhenStarts)
      form.startDate += 24 * hour
      #expect(form.draft.start == Due(at: noon + 45 * hour))
      form.startDate = noon
      form.hasStartTime = false
      #expect(form.draft.start == .day(Day(noon, in: losAngeles)))
      form.hasStartTime = true
      #expect(form.draft.start == Due(at: noon + hour))
      form.hasStartDate = false
      #expect(!form.hasChanges)
    }
  }

  // Whichever of the two dates changes, the start is never after the due date.
  @Test func theStartIsNeverAfterTheDueDate() throws {
    try withHousehold { household, _ in
      let (today, tomorrow) = (try day("2026-12-25"), try day("2026-12-26"))
      let form = form(household)
      form.hasDueDate = true
      form.hasStartDate = true
      #expect(form.draft.start == today && form.draft.due == today)
      form.startDate = noon + 48 * hour
      #expect(form.draft.start == today)
      // The whole due date is time enough.
      #expect(form.startDates.upperBound == noon + 12 * hour - 60)
      form.hasStartTime = true
      form.startDate = noon + 11 * hour
      #expect(form.draft.start == Due(at: noon + 11 * hour))
      form.hasDueTime = true
      #expect(form.draft.due == Due(at: noon + 11 * hour))
      form.dueDate = noon + 24 * hour
      #expect(form.startDates.upperBound == noon + 24 * hour)
      form.startDate = noon + 25 * hour
      #expect(form.draft.start == Due(at: noon + 24 * hour))

      form.hasDueDate = false
      #expect(form.startDates.upperBound == .distantFuture)
      form.hasDueDate = true
      #expect(form.draft.due == tomorrow)
      #expect(form.dueDates.lowerBound == noon + 12 * hour)
      form.dueDate = noon
      #expect(form.draft.due == tomorrow)
      form.hasStartDate = false
      form.dueDate = noon
      #expect(form.draft.due == today)
    }
  }

  // Edits on two phones came to a start after the due date, which the form shows and leaves alone.
  @Test func aStartAfterTheDueDateStaysUntilItChanges() throws {
    try withHousehold { household, _ in
      try household.receiveAssigned(
        "Cake",
        [.start: .string("2026-12-30"), .due: .string("2026-12-28")]
      )
      let form = form(household, try household.task("Cake"))
      #expect(form.startDates.contains(form.startDate))
      #expect(form.dueDates.contains(form.dueDate))
      form.draft.title = "Pie"
      form.save()
      #expect(try household.record("Pie").latestFields == [.title])
      #expect(try household.upcoming(.owner) == ["Pie"])
    }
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

// The lists while the app is open as a task starts.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct StartingTests {
  @Test func aTaskComesOntoTheListWhileTheAppIsOpen() async throws {
    let time = FakeTime()
    let household = try syncingHousehold(of: .owner, at: time)
    try household.add("Shelves", start: Due(at: noon + 2 * hour))
    try household.add("Dishes")
    try household.receiveSams("Trip", [.start: .string("2026-12-26")])
    let (model, sleeper) = opened(household)
    #expect(model.list?.open.map(\.title) == ["Dishes"])
    #expect(model.list?.upcoming.map(\.title) == ["Shelves"])
    let shelves = try household.task("Shelves")
    #expect(model.isWaiting(shelves) && model.moves(of: shelves).isEmpty)
    #expect(model.start(shelves)?.replacing("\u{202F}", with: " ") == "Today, 2:00 PM")

    await sleeper.sleeps(for: .seconds(2 * hour))
    time.advance(by: 2 * hour)
    sleeper.wake()
    await until { model.list?.upcoming.isEmpty == true }
    #expect(model.list?.open.map(\.title) == ["Shelves", "Dishes"])
    #expect(!model.isWaiting(shelves))

    // Then for the other list's.
    model.person = .second
    await sleeper.sleeps(for: .seconds(10 * hour))
    time.advance(by: 10 * hour)
    sleeper.wake()
    await until { model.list?.open.map(\.title) == ["Trip"] }
  }

  // The sheet that reads the other person's task says when it starts, or that it has.
  @Test func aTaskCompletedBeforeItStartsStillStartsLater() throws {
    let time = FakeTime()
    let household = try syncingHousehold(of: .owner, at: time)
    try household.receiveSams(
      "Trip",
      [.start: .string("2026-12-26"), .completedAt: .integer(milliseconds(noon))]
    )
    let (model, _) = opened(household)
    let trip = try household.task("Trip")
    #expect(model.startsLater(trip) && !model.isWaiting(trip))
    time.advance(by: 12 * hour)
    #expect(!model.startsLater(trip))
  }

  // One that starts sooner takes the wait over, and one that starts during a drag comes after it.
  @Test func theWaitFollowsTheListsAndHoldsForADrag() async throws {
    let time = FakeTime()
    let household = try syncingHousehold(of: .owner, at: time)
    try household.add("Shelves", start: Due(at: noon + 2 * hour))
    try household.add("Dishes")
    let (model, sleeper) = opened(household)
    await sleeper.sleeps(for: .seconds(2 * hour))
    try model.open(household.task("Shelves"))
    model.form?.startDate = noon + hour
    model.form?.save()
    #expect(model.failure == nil && model.form == nil)
    try model.setCompleted(household.task("Dishes"), true)
    await sleeper.sleeps(for: .seconds(hour))

    model.setDragging(true)
    time.advance(by: hour)
    model.timeChanged()
    #expect(model.list?.upcoming.map(\.title) == ["Shelves"])
    model.setDragging(false)
    #expect(model.list?.open.map(\.title) == ["Shelves"])
  }

  private func opened(_ household: Household) -> (ListModel, ManualSleeper) {
    let sleeper = ManualSleeper()
    let model = ListModel(
      household: household,
      viewer: Viewer(person: .owner, names: testNames),
      sleeper: sleeper
    )
    model.start()
    return (model, sleeper)
  }
}
