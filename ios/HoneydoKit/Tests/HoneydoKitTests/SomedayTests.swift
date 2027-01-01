import AppSync
import AppSyncPhone
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

extension Household {
  fileprivate func someday(_ person: Person = .owner) throws -> [String] {
    try list(person).someday.map(\.title)
  }

  // Puts a task into Someday, or takes it out, as a swipe does.
  fileprivate func swipe(_ title: String, _ isSomeday: Bool = true) throws {
    try setSomeday(task(title).id, isSomeday)
  }

  // Has a write to a task that this phone holds arrive from the other person's, made this long ago.
  fileprivate func receive(
    _ values: [FieldName: FieldValue],
    for title: String,
    ago: TimeInterval = 0
  ) throws {
    let clock = SyncClock(time: milliseconds(now - ago), counter: 999, phone: UUID())
    let fields = values.mapValues { SyncField($0, clock: clock) }
    try store.receive([SyncRecord(type: .task, id: task(title).id, fields: fields)])
  }

  fileprivate func addProject(_ title: String, of tasks: [String] = []) throws {
    var project = TaskDraft(list: .owner)
    (project.title, project.isProject) = (title, true)
    try add(project)
    for name in tasks {
      var task = TaskDraft(list: .owner)
      (task.title, task.project) = (name, try self.task(title).id)
      try add(task)
    }
  }
}

private let weekly = RepeatRule(every: 1, .done(.week), zone: losAngeles.timeZone.identifier)

// Tasks that wait in Someday, on a phone that Alex uses.
struct SomedayTests {
  @Test func aSwipePutsATaskInOnTopAndTakesItOutOnTop() throws {
    try withHousehold { household, time in
      for title in ["Shelves", "Dishes", "Treehouse", "Taxes"] { try household.add(title) }
      try household.swipe("Shelves")
      #expect(try household.record("Shelves").latestFields == [.someday, .position])
      try household.swipe("Treehouse")
      #expect(try household.open(.owner) == ["Taxes", "Dishes"])
      #expect(try household.someday() == ["Treehouse", "Shelves"])

      time.advance(by: 60)
      try household.swipe("Shelves", false)
      #expect(try household.record("Shelves").latestFields == [.someday, .position])
      #expect(try household.open(.owner) == ["Shelves", "Taxes", "Dishes"])
      #expect(try household.someday() == ["Treehouse"])
      #expect(try household.upcoming(.owner).isEmpty)
    }
  }

  // On the other person's list too, for a task that either of them made.
  @Test func eitherPersonMovesAnyTask() throws {
    try withHousehold { household, _ in
      try household.receiveSams("Dentist")
      try household.add("Rake", to: .second)
      for title in ["Dentist", "Rake"] { try household.swipe(title) }
      #expect(try household.someday(.second) == ["Rake", "Dentist"])
      #expect(try household.record("Rake").id(.assignedBy) == Person.owner.id)
      try household.swipe("Dentist", false)
      #expect(try household.open(.second) == ["Dentist"])
    }
  }

  enum Loss: CaseIterable { case start, due, time, rule, pick, snooze }

  // Only the form puts one of those in, where it says what goes.
  @Test(arguments: Loss.allCases)
  func aSwipeLeavesATaskThatWouldLoseSomething(_ loss: Loss) throws {
    try withHousehold { household, _ in
      try household.add("Mop")
      try household.add("Dishes")
      let tomorrow = try day("2026-12-26")
      switch loss {
      case .start: try household.edit("Dishes") { $0.start = .day(Day(noon, in: losAngeles)) }
      case .due: try household.edit("Dishes") { $0.due = tomorrow }
      case .time: try household.edit("Dishes") { $0.notifyAt = milliseconds(noon + hour) }
      case .rule:
        try household.edit("Dishes") { ($0.due, $0.repeats) = (tomorrow, weekly) }
      case .pick: try household.schedule("Mop", after: "Dishes")
      case .snooze:
        try household.receive(
          [.snoozedUntil: .integer(milliseconds(noon + hour))],
          for: "Dishes"
        )
      }
      let before = try household.record("Dishes")
      #expect(try !household.task("Dishes").canWaitForSomeday)
      try household.swipe("Dishes")
      #expect(try household.record("Dishes") == before)
      #expect(try household.task("Mop").canWaitForSomeday)
    }
  }

  @Test func aSwipeLeavesATaskThatIsDoneOrInAProject() throws {
    try withHousehold { household, _ in
      try household.addProject("Garden", of: ["Weed"])
      try household.add("Dishes")
      try household.add("Taxes")
      try household.swipe("Taxes")
      for title in ["Dishes", "Taxes"] {
        try household.setCompleted(household.task(title).id, true)
      }
      for (title, isSomeday) in [("Weed", true), ("Dishes", true), ("Taxes", false)] {
        let before = try household.record(title)
        #expect(try !household.task(title).canWaitForSomeday)
        try household.swipe(title, isSomeday)
        #expect(try household.record(title) == before, "\(title)")
      }
    }
  }

  // Each only just later than it was given, as `aDateWinsWhicheverCameFirst` needs.
  @Test func theFormTakesEveryDateAndKeepsTheHistory() throws {
    try withHousehold { household, time in
      try household.add("Filters", due: Due(at: noon + hour))
      try household.edit("Filters") {
        ($0.start, $0.repeats) = (Due(at: noon), weekly)
        ($0.notifyWhenStarts, $0.notifyAt) = (true, milliseconds(noon + 2 * hour))
      }
      try household.setCompleted(household.task("Filters").id, true)
      time.advance(by: hour)
      let before = try household.record("Filters")
      #expect(before.isTimed && before.history.done.count == 1)

      try household.edit("Filters") { $0.isSomeday = true }
      let after = try household.record("Filters")
      #expect(after.latestFields == [.someday, .position])
      for field in SyncRecord.timing { #expect(after.value(field) == .null, "\(field)") }
      #expect(after.history == before.history)
      #expect(try household.someday() == ["Filters"])
      #expect(try household.upcoming(.owner).isEmpty && household.completed(.owner).isEmpty)
      #expect(try household.task("Filters").timesDoneLabel == "Done 1 time")
    }
  }

  // One that someone makes there has nothing else to write.
  @Test func aNewTaskGoesStraightIn() throws {
    try withHousehold { household, _ in
      try household.add("Shelves")
      try household.swipe("Shelves")
      var draft = TaskDraft(list: .owner)
      (draft.title, draft.isSomeday, draft.due) = ("Treehouse", true, try day("2026-12-26"))
      try household.add(draft)
      #expect(
        try household.record("Treehouse").latestFields == [.title, .list, .position, .someday]
      )
      #expect(try household.someday() == ["Treehouse", "Shelves"])
    }
  }

  // With a start to come, it goes to Upcoming, and otherwise onto the list on top.
  @Test func aDateInTheFormTakesATaskOut() throws {
    try withHousehold { household, _ in
      for title in ["Trip", "Taxes", "Shelves"] {
        try household.add(title)
        try household.swipe(title)
      }
      try household.add("Dishes")
      try household.edit("Trip") { ($0.isSomeday, $0.start) = (false, try? day("2026-12-26")) }
      try household.edit("Taxes") { ($0.isSomeday, $0.due) = (false, try? day("2026-12-31")) }
      try household.edit("Shelves") { $0.isSomeday = false }
      #expect(try household.upcoming(.owner) == ["Trip"])
      #expect(try household.open(.owner) == ["Shelves", "Taxes", "Dishes"])
      #expect(try household.someday().isEmpty)
    }
  }

  @Test func assigningOneKeepsItInSomeday() throws {
    try withHousehold { household, _ in
      for title in ["Shelves", "Treehouse"] {
        try household.add(title)
        try household.swipe(title)
      }
      try household.edit("Shelves") {
        ($0.list, $0.notifyNow, $0.notifyWhenDone) = (.second, true, true)
      }
      let record = try household.record("Shelves")
      #expect(record.bool(.notifyNow) && record.bool(.notifyWhenDone))
      #expect(record.fields[.notifyAt] == nil && record.fields[.snoozedUntil] == nil)
      #expect(try household.someday() == ["Treehouse"])
      #expect(try household.someday(.second) == ["Shelves"])

      // In one edit with its dates, and for a new one.
      try household.add("Trip", due: day("2026-12-26"))
      try household.edit("Trip") { ($0.list, $0.isSomeday) = (.second, true) }
      var draft = TaskDraft(list: .second)
      (draft.title, draft.isSomeday, draft.notifyNow) = ("Cake", true, true)
      try household.add(draft)
      #expect(try household.someday(.second) == ["Cake", "Trip", "Shelves"])
      #expect(try household.record("Cake").bool(.notifyNow))
    }
  }

  // An older build assigns one with each way to notify, none of which is a date.
  @Test func staysWhenAnOlderBuildAssignsIt() throws {
    try withHousehold { household, time in
      try household.add("Shelves")
      try household.swipe("Shelves")
      time.advance(by: 60)
      try household.receive(
        [
          .list: .id(Person.second.id), .assignedBy: .id(Person.second.id), .notifyAt: .null,
          .notifyNow: .bool(false), .snoozedUntil: .null,
          .position: .string("1000000000000000001"),
        ],
        for: "Shelves"
      )
      #expect(try household.someday(.second) == ["Shelves"])
    }
  }

  // The other person moved it to their list before their phone heard that it was there, which set its time to
  // notify later than that. What they do with it next takes no date away either.
  @Test(arguments: [true, false])
  func staysThroughWhatFollowsAnAssignment(isHidden: Bool) throws {
    try withHousehold { household, time in
      try household.add("Shelves", to: .second)
      try household.swipe("Shelves")
      time.advance(by: 60)
      try household.receive(
        [
          .list: .id(Person.owner.id), .assignedBy: .id(Person.owner.id), .notifyAt: .null,
          .notifyNow: .bool(false), .snoozedUntil: .null, .markedPrivate: .bool(false),
          .hiddenByOwner: .bool(false),
        ],
        for: "Shelves"
      )
      #expect(try household.someday() == ["Shelves"])
      time.advance(by: 60)
      try household.edit("Shelves") {
        if isHidden { $0.isPrivate = true } else { $0.list = .second }
      }
      #expect(try household.someday(isHidden ? .owner : .second) == ["Shelves"])
    }
  }

  @Test func oneThatIsPutBackReturnsThere() throws {
    try withHousehold { household, _ in
      for title in ["Shelves", "Treehouse"] {
        try household.add(title)
        try household.swipe(title)
      }
      let id = try household.task("Shelves").id
      try household.setCompleted(id, true)
      #expect(try household.someday() == ["Treehouse"])
      #expect(try household.completed(.owner) == ["Shelves"])
      try household.setCompleted(id, false)
      #expect(try household.someday() == ["Treehouse", "Shelves"])

      try household.delete(id)
      #expect(try household.someday() == ["Treehouse"])
      #expect(try household.deleted(.owner).map(\.title) == ["Shelves"])
      try household.restore(id)
      #expect(try household.someday() == ["Treehouse", "Shelves"])
    }
  }

  @Test func aDragMovesOneAndSortingLeavesItAlone() throws {
    try withHousehold { household, _ in
      for title in ["Three", "Two", "One"] {
        try household.add(title)
        try household.swipe(title)
      }
      try household.add("Taxes", due: day("2026-12-31"))
      try household.add("Dishes")
      let two = try household.task("Two").id
      try household.move(two, before: nil)
      #expect(try household.someday() == ["One", "Three", "Two"])
      try household.move(two, before: household.task("One").id)
      #expect(try household.someday() == ["Two", "One", "Three"])
      // Nothing on the list is in order with it.
      #expect(throws: Household.Failure.self) {
        try household.move(two, before: household.task("Dishes").id)
      }
      let before = try household.record("Two")
      try household.sortByDue(.owner)
      #expect(try household.open(.owner) == ["Taxes", "Dishes"])
      #expect(try household.someday() == ["Two", "One", "Three"])
      #expect(try household.record("Two") == before)
    }
  }

  @Test func aProjectGoesInWithItsTasks() throws {
    try withHousehold { household, _ in
      try household.addProject("Garden", of: ["Dig", "Weed"])
      try household.add("Plant")
      try household.swipe("Garden")
      #expect(try household.open(.owner) == ["Plant"])
      let garden = try #require(try household.list(.owner).someday.first)
      #expect(garden.tasks.map(\.title) == ["Dig", "Weed"])

      // A task that is in Someday itself can go into it, and is no longer there once it leaves that.
      try household.swipe("Plant")
      try household.edit("Plant") { $0.project = garden.id }
      #expect(try household.someday() == ["Garden"])
      #expect(try !household.record("Plant").bool(.someday))
      try household.edit("Plant") { $0.project = nil }
      #expect(try household.open(.owner) == ["Plant"])
      try household.swipe("Garden", false)
      #expect(try household.open(.owner) == ["Garden", "Plant"])
    }
  }

  // Straight into Someday from a project, whose dates, if it was given any there, count for nothing.
  @Test func aTaskGoesInFromAProject() throws {
    try withHousehold { household, _ in
      try household.addProject("Garden", of: ["Weed", "Dig"])
      try household.receive([.due: .string("2026-12-30")], for: "Weed")
      for title in ["Weed", "Dig"] {
        try household.edit(title) { ($0.project, $0.isSomeday) = (nil, true) }
      }
      #expect(try household.someday() == ["Dig", "Weed"])
      #expect(try household.record("Weed").value(.due) == .null)
    }
  }

  // One whose project someone deleted is on the list, though it still names that.
  @Test func aTaskWhoseProjectIsGoneGoesIn() throws {
    try withHousehold { household, time in
      try household.addProject("Garden", of: ["Dig"])
      let garden = try household.task("Garden").id
      try household.delete(garden)
      time.advance(by: 60)
      try household.receive(
        "Weed",
        [
          .list: .id(Person.owner.id), .position: .string("1000000000000000001"),
          .project: .id(garden), .due: .string("2026-12-30"),
        ]
      )
      #expect(try household.open(.owner) == ["Weed"])
      #expect(try household.task("Weed").canWaitForSomeday)
      try household.swipe("Weed")
      #expect(try household.someday() == ["Weed"])
      let record = try household.record("Weed")
      #expect(record.projectID == nil && !record.isTimed)
    }
  }

  // Whether the other person's phone gave it the date before or after this one put it there.
  @Test(arguments: [30, 0] as [TimeInterval])
  func aDateWinsWhicheverCameFirst(ago: TimeInterval) throws {
    try withHousehold { household, time in
      try household.add("Trip", start: day("2026-12-24"), due: day("2026-12-26"))
      time.advance(by: 60)
      try household.edit("Trip") { $0.isSomeday = true }
      #expect(try household.someday() == ["Trip"])
      try household.receive([.due: .string("2026-12-29")], for: "Trip", ago: ago)
      #expect(try household.someday().isEmpty)
      let trip = try household.task("Trip")
      #expect(try household.open(.owner) == ["Trip"])
      #expect(try trip.due == day("2026-12-29") && trip.start == nil)

      time.advance(by: 60)
      try household.edit("Trip") { $0.due = nil }
      #expect(try household.open(.owner) == ["Trip"])
      #expect(try household.someday().isEmpty)
    }
  }

  // What took it out was another time to notify, which assigning it takes away again.
  @Test func assigningOneThatADateTookOutKeepsItOut() throws {
    try withHousehold { household, time in
      try household.add("Trip")
      try household.swipe("Trip")
      time.advance(by: 60)
      try household.receive([.notifyAt: .integer(milliseconds(noon + hour))], for: "Trip")
      #expect(try household.open(.owner) == ["Trip"])
      time.advance(by: 60)
      try household.edit("Trip") { ($0.notifyAt, $0.list) = (nil, .second) }
      #expect(try household.open(.second) == ["Trip"])
      #expect(try household.someday(.second).isEmpty)
    }
  }

  // Another phone gave the task a date, or a later one, since the form opened.
  @Test(arguments: [nil, "2026-12-26"])
  func aDateThatCameWhileTheFormWasOpenStays(first: String?) throws {
    try withHousehold { household, time in
      try household.add("Trip", due: first.map { try day($0) })
      let task = try household.task("Trip")
      let opened = try household.draft(of: task)
      time.advance(by: 60)
      try household.receive([.due: .string("2026-12-29")], for: "Trip")
      var draft = opened
      draft.isSomeday = true
      time.advance(by: 60)
      try household.save(draft, over: opened, to: task.id)
      #expect(try household.open(.owner) == ["Trip"])
      #expect(try household.task("Trip").due == day("2026-12-29"))
    }
  }

  // A start that only a moved turn had, which nobody did before the next came.
  @Test func theFormTakesAStartThatWentWithItsTurn() throws {
    try withHousehold { household, time in
      let rule = RepeatRule(
        every: 1,
        .schedule(.week([7]), missed: .move),
        zone: losAngeles.timeZone.identifier
      )
      try household.add("Trash", due: day("2026-12-26"))
      try household.edit("Trash") { $0.repeats = rule }
      try household.edit("Trash") {
        ($0.due, $0.start) = (try? day("2026-12-28"), try? day("2026-12-27"))
      }
      time.advance(by: 14 * 24 * hour)
      #expect(try household.task("Trash").start == nil)
      #expect(try household.record("Trash").value(.start) != .null)
      try household.edit("Trash") { $0.isSomeday = true }
      #expect(try household.someday() == ["Trash"])
      #expect(try !household.record("Trash").isTimed)
    }
  }

  // It schedules a task whose template the other person hid, which this phone lacks, so the form shows none.
  @Test func theFormTakesAPickThatDoesNotCount() throws {
    try withHousehold { household, time in
      try household.add("Kitchen")
      let pick = Pick(template: UUID(), every: 3, .day, zone: losAngeles.timeZone.identifier)
      try household.receive([.repeats: pick.value], for: "Kitchen")
      time.advance(by: 60)
      #expect(try household.draft(of: household.task("Kitchen")).picked == nil)
      try household.edit("Kitchen") { $0.isSomeday = true }
      #expect(try household.someday() == ["Kitchen"])
    }
  }

  // Another phone put the task there while this one's form was open, for something else.
  @Test func anotherEditLeavesItThere() throws {
    try withHousehold { household, time in
      try household.add("Trip")
      let task = try household.task("Trip")
      let opened = try household.draft(of: task)
      time.advance(by: 60)
      try household.receive([.someday: .bool(true)], for: "Trip")
      var draft = opened
      draft.title = "Big trip"
      time.advance(by: 60)
      try household.save(draft, over: opened, to: task.id)
      #expect(try household.someday() == ["Big trip"])
      #expect(try household.record("Big trip").latestFields == [.title])
    }
  }

  @Test func theBadgeLeavesItOut() throws {
    try withHousehold { household, _ in
      try household.add("Dishes", due: day("2026-12-25"))
      try household.add("Trip", due: day("2026-12-24"))
      #expect(try household.store.read(household.dueCount) == 2)
      try household.edit("Trip") { $0.isSomeday = true }
      #expect(try household.store.read(household.dueCount) == 1)
    }
  }

  @Test func hidingOneKeepsItThere() throws {
    try withHousehold { household, _ in
      try household.add("Gift")
      try household.swipe("Gift")
      try household.edit("Gift") { $0.isPrivate = true }
      #expect(try household.someday() == ["Gift"])
      #expect(try household.task("Gift").isPrivate)
    }
  }
}

// Someday in the form and on the list that shows.
@MainActor
struct SomedayFormTests {
  private func opened(_ household: Household) -> ListModel {
    let model = ListModel(household: household, viewer: Viewer(person: .owner, names: testNames))
    model.start()
    return model
  }

  private func form(of title: String, in model: ListModel) throws -> TaskFormModel {
    model.timeChanged()
    model.form = nil
    guard case .shown = model.state, let list = model.list else {
      throw Household.Failure.missing
    }
    model.edit(try #require(list.all.first { $0.title == title }))
    return try #require(model.form)
  }

  @Test func anotherChoiceBringsTheDatesBack() throws {
    try withHousehold { household, _ in
      let (start, due) = (try day("2026-12-28"), Due(at: noon + 96 * hour))
      try household.add("Filters", start: start, due: due)
      try household.edit("Filters") {
        ($0.repeats, $0.notifyAt) = (weekly, milliseconds(noon + 72 * hour))
      }
      let before = try household.record("Filters")
      let model = opened(household)
      let form = try form(of: "Filters", in: model)
      #expect(form.starts == .onDate && !form.isUndated)
      form.starts = .someday
      #expect(form.isSomeday && form.isUndated && form.hasChanges && form.canSave)
      form.starts = .onDate
      #expect(!form.hasChanges)
      #expect(form.draft.start == start && form.draft.due == due)
      #expect(form.repeats == .afterDone && form.hasNotifyTime && form.draft.notifyWhenDue)

      // Now brings back all but the start.
      form.starts = .someday
      form.starts = .now
      #expect(form.draft.start == nil && form.draft.due == due && form.repeats == .afterDone)
      // Closing the form writes nothing.
      form.starts = .someday
      model.form = nil
      #expect(try household.record("Filters") == before)
      #expect(try household.upcoming(.owner) == ["Filters"])
    }
  }

  @Test func savesTheChoice() throws {
    try withHousehold { household, _ in
      let model = opened(household)
      model.add()
      var form = try #require(model.form)
      #expect(form.starts == .now)
      #expect(TaskFormModel.Starts.allCases.map(\.label) == ["Now", "On a Date", "Someday"])
      form.draft.title = "Treehouse"
      form.starts = .someday
      form.save()
      model.timeChanged()
      #expect(model.list?.someday.map(\.title) == ["Treehouse"])
      #expect(model.list?.isEmpty == false)

      form = try self.form(of: "Treehouse", in: model)
      #expect(form.starts == .someday && !form.hasChanges)
      form.starts = .onDate
      #expect(try form.draft.start == day("2026-12-26"))
      form.starts = .someday
      #expect(!form.hasChanges)
      form.starts = .now
      form.save()
      model.timeChanged()
      #expect(model.list?.open.map(\.title) == ["Treehouse"])
      #expect(model.list?.someday.isEmpty == true)
    }
  }

  // A place in a project, or a project's own form, goes with the choice as with the dates.
  @Test func aProjectTakesItsPlace() throws {
    try withHousehold { household, _ in
      try household.addProject("Garden")
      try household.add("Weed")
      try household.swipe("Garden")
      let model = opened(household)
      #expect(model.list?.someday.map(\.title) == ["Garden"])
      let form = try form(of: "Weed", in: model)
      #expect(form.lists.first?.projects.map(\.title) == ["Garden"])
      form.starts = .someday
      form.place = .project(try household.task("Garden").id)
      #expect(!form.isSomeday && form.isInProject)
      form.place = .list(.owner)
      #expect(form.isSomeday)
      form.place = .project(try household.task("Garden").id)
      form.save()
      #expect(try household.someday() == ["Garden"])
      #expect(try household.task("Garden").tasks.map(\.title) == ["Weed"])

      model.timeChanged()
      model.edit(try #require(model.list?.someday.first))
      #expect(model.form?.starts == .someday && model.form?.title == "Edit Project")
    }
  }

  // The task schedules another, whose template nothing else leads to.
  @Test func warnsOfATemplateThatEnds() throws {
    try withHousehold { household, _ in
      for title in ["Mop", "Hidden", "Kitchen"] { try household.add(title) }
      try household.edit("Hidden") { $0.isPrivate = true }
      try household.schedule("Mop", after: "Kitchen")
      let model = opened(household)
      let form = try form(of: "Kitchen", in: model)
      #expect(form.scheduleWarning == nil)
      form.starts = .someday
      #expect(form.scheduleWarning == "The template for Mop goes once you save.")
      #expect(form.canSave)
      // What it picks no longer matters, so it can't keep the task visible either.
      form.pick(try household.record("Hidden").templateID)
      #expect(form.canSave)
      form.save()
      #expect(form.failure == nil)
      #expect(try household.someday() == ["Kitchen"])
      #expect(try household.list(.owner).templates.isEmpty)
      #expect(try household.record("Kitchen").pick == nil)
    }
  }

  // Between what is to come and what is done, and picking one leaves it where it is.
  @Test func theListToPickFromGroupsThem() throws {
    try withHousehold { household, _ in
      try household.add("Treehouse", note: "Ask Kim")
      try household.add("Trip", start: day("2026-12-28"))
      try household.add("Oven")
      try household.setCompleted(household.task("Oven").id, true)
      try household.add("Mop")
      try household.add("Kitchen")
      try household.swipe("Treehouse")
      let form = try form(of: "Kitchen", in: opened(household))
      let choices = form.pickSections(matching: "").flatMap(\.choices)
      #expect(
        choices.map { "\($0.title) | \($0.detail)" } == [
          "Mop | ", "Trip | Starts Mon, Dec 28", "Treehouse | Someday \u{00B7} Ask Kim",
          "Oven | Completed",
        ]
      )
      form.repeats = .afterDone
      form.pick(try #require(choices.first { $0.title == "Treehouse" }).id)
      form.save()
      #expect(form.failure == nil)
      #expect(try household.someday() == ["Treehouse"])
      #expect(try !household.template("Treehouse").isSomeday)
      // What comes of it is on the list, or in Upcoming, as any other entry is.
      try household.setCompleted(household.task("Kitchen").id, true)
      #expect(try household.upcoming(.owner).contains("Treehouse"))
      #expect(try household.someday() == ["Treehouse"])
    }
  }

  // What a drag and a swipe do, which VoiceOver offers too.
  @Test func theListMovesThem() throws {
    try withHousehold { household, _ in
      for title in ["Dishes", "Two", "One"] { try household.add(title) }
      let model = opened(household)
      for title in ["Two", "One"] { model.setSomeday(try household.task(title), true) }
      #expect(model.list?.someday.map(\.title) == ["One", "Two"])
      #expect(try model.moves(of: household.task("One")) == [.down, .toBottom])
      #expect(try model.moves(of: household.task("Dishes")).isEmpty)
      model.move(try household.task("One"), .down)
      #expect(model.list?.someday.map(\.title) == ["Two", "One"])
      model.moveTask(at: [1], to: 0, among: try #require(model.list?.someday))
      #expect(model.list?.someday.map(\.title) == ["One", "Two"])
      model.setSomeday(try household.task("Two"), false)
      #expect(model.list?.open.map(\.title) == ["Two", "Dishes"])
      #expect(model.failure == nil)
    }
  }
}
