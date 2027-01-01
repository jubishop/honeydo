import AppSync
import AppSyncPhone
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

// Every day, moving on when one is missed.
private let daily = RepeatRule(
  every: 1,
  .schedule(.any, missed: .move),
  zone: "America/Los_Angeles"
)

extension Household {
  // Adds a project with these tasks, to the list of whoever uses the phone unless `list` says otherwise. One
  // that repeats is due today.
  fileprivate func addProject(
    _ title: String,
    _ tasks: String...,
    to list: Person = .owner,
    repeats: RepeatRule? = nil,
    isPrivate: Bool = false
  ) throws {
    var draft = TaskDraft(list: list)
    (draft.isProject, draft.title, draft.isPrivate) = (true, title, isPrivate)
    if let repeats { (draft.due, draft.repeats) = (.day(Day(now, in: losAngeles)), repeats) }
    try add(draft)
    for task in tasks { try add(task, in: title) }
  }

  // Adds a task with these items to a project.
  fileprivate func add(_ title: String, in project: String, _ items: String...) throws {
    let project = try task(project)
    var draft = TaskDraft(list: project.list)
    (draft.title, draft.project) = (title, project.id)
    draft.checklist = items.map { TaskDraft.Item(text: $0) }
    try add(draft)
  }

  fileprivate func complete(_ title: String, _ completed: Bool = true) throws {
    try setCompleted(task(title).id, completed)
  }

  fileprivate func check(_ text: String, of title: String) throws {
    let task = try task(title)
    let item = try #require(task.checklist.first { $0.text == text }, "No item \(text)")
    try setChecked(item.id, of: task.id, true)
  }

  // Moves a task as the form does, into a project, or with nil onto a list.
  fileprivate func put(_ title: String, in project: String?, on list: Person = .owner) throws {
    let project = try project.map(task)
    try edit(title) { ($0.project, $0.list) = (project?.id, project?.list ?? list) }
  }

  // A project's tasks in order, each with its items, and the done and checked ones marked.
  fileprivate func tasks(of project: String) throws -> [String] {
    try task(project).tasks
      .map { task in
        let items = task.checklist.map { $0.isChecked ? "\($0.text) *" : $0.text }
        let title = task.isCompleted ? "\(task.title) *" : task.title
        return items.isEmpty ? title : "\(title) (\(items.joined(separator: ", ")))"
      }
  }

  // The same for each entry of its history, from the latest, after its day, and "missed" for one that
  // nobody finished.
  fileprivate func history(of project: String) throws -> [String] {
    func text(_ item: ItemHistory.Item) -> String {
      let title = item.isChecked ? "\(item.text) *" : item.text
      return item.items.isEmpty
        ? title : "\(title) (\(item.items.map(text).joined(separator: ", ")))"
    }
    return try task(project).history(in: losAngeles)
      .map { entry in
        let day = Day(entry.date, in: losAngeles).day
        return ([entry.isFinished ? "\(day)" : "\(day) missed"] + entry.items.map(text))
          .joined(separator: ", ")
      }
  }

  // What the phone's records say of a task, which decides who may see it.
  fileprivate func copy(_ title: String) throws -> (list: UUID?, assigner: UUID?, isPrivate: Bool) {
    let record = try record(title)
    return (record.id(.list), record.assigner, record.isPrivate)
  }
}

// Projects and the tasks in them. It is Friday, December 25, 2026, at noon.
struct ProjectTests {
  @Test func addsTasksToAProject() throws {
    try withHousehold { household, _ in
      try household.add("Dishes")
      try household.addProject("Garden", "Dig", "Weed")
      try household.add("Plant", in: "Garden", "Beds", "Paths")
      #expect(try household.open(.owner) == ["Garden", "Dishes"])
      #expect(try household.tasks(of: "Garden") == ["Dig", "Weed", "Plant (Beds, Paths)"])
      let garden = try household.task("Garden")
      #expect(garden.isProject && garden.tasksLabel == "0 of 3" && garden.checklistLabel == nil)
      #expect(try household.task("Dig").project?.title == "Garden")
      #expect(
        try household.record("Dig").latestFields == [.title, .list, .project, .position]
      )

      // One that is done stays where it is, and the last leaves the project open.
      for title in ["Weed", "Dig", "Plant"] { try household.complete(title) }
      #expect(try household.tasks(of: "Garden") == ["Dig *", "Weed *", "Plant * (Beds, Paths)"])
      #expect(try household.task("Garden").tasksLabel == "3 of 3")
      #expect(try household.open(.owner) == ["Garden", "Dishes"])
      #expect(try household.completed(.owner).isEmpty)

      // Completing one with tasks left leaves them.
      try household.complete("Weed", false)
      try household.complete("Garden")
      #expect(try household.completed(.owner) == ["Garden"])
      #expect(try household.tasks(of: "Garden") == ["Dig *", "Weed", "Plant * (Beds, Paths)"])
    }
  }

  @Test func givesTheTasksOfAProjectAnyOrder() throws {
    try withHousehold { household, _ in
      try household.addProject("Garden", "One", "Two", "Three")
      func move(_ title: String, before next: String?) throws -> [String] {
        try household.move(
          household.task(title).id,
          before: try next.map { try household.task($0).id }
        )
        return try household.tasks(of: "Garden")
      }
      let before = try household.record("One")
      #expect(try move("Three", before: "One") == ["Three", "One", "Two"])
      #expect(try household.record("One") == before)
      #expect(try move("Three", before: "Two") == ["One", "Three", "Two"])
      #expect(try move("One", before: nil) == ["Three", "Two", "One"])
      try household.complete("Two")
      #expect(try move("One", before: "Two") == ["Three", "One", "Two *"])
    }
  }

  // A repeating one keeps the times it was done.
  @Test func aTaskThatGoesIntoAProjectLosesItsDates() throws {
    try withHousehold { household, time in
      try household.addProject("Garden", "Dig")
      try household.add("Water", start: day("2026-12-24"), due: day("2026-12-25"))
      try household.edit("Water") { draft in
        (draft.repeats, draft.notifyAt) = (daily, milliseconds(noon) + 3_600_000)
        draft.remindEvery = RemindInterval(every: 1, .day, zone: losAngeles.timeZone.identifier)
      }
      try household.complete("Water")
      try household.put("Water", in: "Garden")
      #expect(try household.tasks(of: "Garden") == ["Dig", "Water"])
      let water = try household.task("Water")
      #expect(water.turn == Turn() && water.repeats == nil && water.timesDone.count == 1)
      let record = try household.record("Water")
      for field in [FieldName.start, .due, .repeats, .notifyAt, .remindEvery] {
        #expect(record.value(field) == .null, "\(field.rawValue)")
      }

      // Back on the list, it goes on top, with the dates that the form gave it.
      time.advance(by: hour)
      try household.edit("Water") { ($0.project, $0.due) = (nil, .time(milliseconds(noon))) }
      #expect(try household.open(.owner) == ["Water", "Garden"])
      let moved = try household.task("Water")
      #expect(moved.due == .time(milliseconds(noon)) && moved.notifyWhenDue && moved.start == nil)
      #expect(try household.tasks(of: "Garden") == ["Dig"])
    }
  }

  @Test func aTaskGoesBetweenProjectsOnBothLists() throws {
    try withHousehold { household, _ in
      try household.addProject("Garden", "Dig", "Weed")
      try household.addProject("Kitchen", "Paint", to: .second)
      #expect(try household.copy("Paint") == (Person.second.id, Person.owner.id, false))

      // Into the other person's, it is assigned to them, as from whoever moved it.
      try household.edit("Weed") { draft in
        draft.list = .second
        draft.project = try? household.task("Kitchen").id
        (draft.notifyNow, draft.notifyWhenDone) = (true, true)
      }
      #expect(try household.tasks(of: "Kitchen") == ["Paint", "Weed"])
      #expect(try household.task("Weed").assignedBy == .owner)
      let record = try household.record("Weed")
      #expect(record.bool(.notifyNow) && record.bool(.notifyWhenDone))

      // Within their list, it stays as it was.
      try household.addProject("Shed", to: .second)
      try household.put("Weed", in: "Shed")
      #expect(try household.task("Weed").assignedBy == .owner)
      #expect(try household.record("Weed").fields[.list] == record.fields[.list])

      try household.put("Weed", in: "Garden")
      #expect(try household.tasks(of: "Garden") == ["Dig", "Weed"])
      #expect(try household.copy("Weed") == (Person.owner.id, nil, false))
    }
  }

  // The write that puts it there hides it too, so the other person's phone hears only that it went.
  @Test func aTaskIsPrivateWhenItsProjectIs() throws {
    try withHousehold { household, _ in
      try household.addProject("Gifts", "Wrap", isPrivate: true)
      #expect(try household.copy("Wrap") == (Person.owner.id, nil, true))
      try household.add("Cake")
      try household.put("Cake", in: "Gifts")
      let cake = try household.record("Cake")
      #expect(cake.isPrivate && cake.fields[.markedPrivate]?.clock == cake.fields[.project]?.clock)

      try household.addProject("Garden")
      try household.put("Cake", in: "Garden")
      #expect(try household.copy("Cake") == (Person.owner.id, nil, false))
      #expect(try !household.task("Cake").isPrivate)

      // It leaves with what the form says, which starts as its project has it.
      try household.put("Wrap", in: nil)
      #expect(try household.copy("Wrap") == (Person.owner.id, nil, true))

      // One that the other person assigned can't be hidden from them.
      try household.receiveAssigned("Ice")
      #expect(throws: Household.Failure.missingProject) { try household.put("Ice", in: "Gifts") }
    }
  }

  // Those that were deleted go along, so they can still be put back there.
  @Test func movingAProjectTakesItsTasksAlong() throws {
    try withHousehold { household, _ in
      try household.addProject("Garden", "Dig", "Weed", isPrivate: true)
      try household.delete(household.task("Weed").id)
      try household.edit("Garden") { ($0.list, $0.notifyNow) = (.second, true) }
      #expect(try household.open(.second) == ["Garden"] && household.open(.owner).isEmpty)
      let weed = try #require(try household.deleted(.second).first)
      #expect(weed.title == "Weed" && weed.project == "Garden")
      try household.restore(weed.id)
      #expect(try household.tasks(of: "Garden") == ["Dig", "Weed"])
      #expect(try household.record("Garden").bool(.notifyNow))
      for title in ["Dig", "Weed"] {
        #expect(try household.copy(title) == (Person.second.id, Person.owner.id, false))
        #expect(try !household.record(title).bool(.notifyNow))
      }

      try household.edit("Garden") { ($0.list, $0.isPrivate) = (.owner, true) }
      for title in ["Garden", "Dig", "Weed"] {
        #expect(try household.copy(title) == (Person.owner.id, nil, true))
      }
    }
  }

  @Test func hidingAProjectHidesItsTasks() throws {
    try withHousehold { household, _ in
      try household.addProject("Garden", "Dig", "Weed")
      try household.delete(household.task("Weed").id)
      for isPrivate in [true, false] {
        try household.edit("Garden") { $0.isPrivate = isPrivate }
        #expect(try household.copy("Dig") == (Person.owner.id, nil, isPrivate))
        #expect(try household.deleted(.owner).map(\.isPrivate) == [isPrivate])
      }
    }
  }

  @Test func deletingAProjectTakesItsTasksAlong() throws {
    try withHousehold { household, _ in
      try household.addProject("Garden", "Dig", "Weed", "Plant")
      try household.complete("Dig")
      try household.delete(household.task("Plant").id)
      let before = try household.record("Dig")
      let id = try household.task("Garden").id
      try household.delete(id)
      #expect(try household.open(.owner).isEmpty && household.completed(.owner).isEmpty)
      // The one that was deleted before goes back onto the list now.
      #expect(try household.deleted(.owner).map(\.title) == ["Garden", "Plant"])
      #expect(try household.deleted(.owner).map(\.project) == [nil, nil])

      try household.restore(id)
      #expect(try household.tasks(of: "Garden") == ["Dig *", "Weed"])
      #expect(try household.record("Dig") == before)
      #expect(try household.deleted(.owner).map(\.project) == ["Garden"])

      try household.delete(id)
      try household.restore(try #require(try household.deleted(.owner).last).id)
      #expect(try household.open(.owner) == ["Plant"])
      #expect(try household.task("Plant").project == nil)
    }
  }

  // Adds one more than fits, and one to a project that was completed.
  @Test func refusesATaskThatAProjectHasNoPlaceFor() throws {
    try withHousehold { household, _ in
      try household.addProject("Garden")
      for number in 1...SyncLimits.projectTasks {
        try household.add("Task \(number)", in: "Garden")
      }
      #expect(throws: Household.Failure.fullProject) { try household.add("Last", in: "Garden") }
      try household.addProject("Kitchen")
      try household.complete("Kitchen")
      #expect(throws: Household.Failure.missingProject) { try household.add("Last", in: "Kitchen") }
    }
  }

  @Test func onlyTheProjectIsDue() throws {
    try withHousehold { household, _ in
      try household.addProject("Garden", "Dig", "Weed", repeats: daily)
      // As when Sam gives a task a date while Alex moves it into the project.
      let dig = try household.task("Dig").id
      try household.store.edit { $0.write(.task, dig, [.due: .integer(milliseconds(noon))]) }
      #expect(try household.task("Dig").due == nil)
      #expect(try household.store.read(household.dueCount) == 1)
      try household.complete("Garden")
      #expect(try household.store.read(household.dueCount) == 0)
    }
  }
}

// What becomes of a project's tasks when the other person changes the project meanwhile, as Alex's phone
// has it.
struct ProjectMergeTests {
  private static let garden = uuid(1)
  private static let dig = uuid(2)

  private static func uuid(_ number: UInt8) -> UUID {
    UUID(uuid: (0x9A, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, number))
  }

  // Has the garden, or a task in it, arrive from Sam's phone, as of `minute`.
  private static func receive(
    _ id: UUID,
    _ values: [FieldName: FieldValue],
    at minute: Int = 0,
    by household: Household
  ) throws {
    let time = milliseconds(noon) + (minute - 60) * 60_000
    let clock = SyncClock(time: time, counter: 0, phone: uuid(9))
    try household.store.receive([
      SyncRecord(type: .task, id: id, fields: values.mapValues { SyncField($0, clock: clock) })
    ])
  }

  private static func garden(
    on list: Person,
    _ values: [FieldName: FieldValue] = [:]
  ) -> [FieldName: FieldValue] {
    let project: [FieldName: FieldValue] = [
      .title: .string("Garden"), .isProject: .bool(true), .list: .id(list.id),
      .position: .string("1"),
    ]
    return project.merging(values) { $1 }
  }

  private static func dig(
    on list: Person,
    _ values: [FieldName: FieldValue] = [:]
  ) -> [FieldName: FieldValue] {
    let task: [FieldName: FieldValue] = [
      .title: .string("Dig"), .project: .id(garden), .list: .id(list.id), .position: .string("1"),
    ]
    return task.merging(values) { $1 }
  }

  // Until the project arrives, or once it was hidden.
  @Test func aTaskWhoseProjectIsNotHereShowsWhereItStillCan() throws {
    for (list, assigner, isShown) in [
      (Person.owner, nil, true), (.owner, Person.second, true), (.second, .owner, true),
      (.second, nil, false),
    ] {
      try withHousehold { household, _ in
        let assignment = assigner.map { [FieldName.assignedBy: FieldValue.id($0.id)] }
        try Self.receive(Self.dig, Self.dig(on: list, assignment ?? [:]), by: household)
        #expect(try household.open(list) == (isShown ? ["Dig"] : []))
        let notification = NotificationContent(category: .assigned, task: Self.dig)
        let isCurrent = try household.store.read { try household.isCurrent(notification, in: $0) }
        #expect(isCurrent == (list == .owner))
        try Self.receive(Self.garden, Self.garden(on: list), by: household)
        #expect(try household.open(list) == ["Garden"])
        #expect(try household.tasks(of: "Garden") == ["Dig"])
      }
    }
  }

  // Deleted by a phone that didn't have the task yet, or by an older build, which names none.
  @Test func aTaskThatDidNotGoWithItsProjectComesOntoTheList() throws {
    try withHousehold { household, _ in
      try Self.receive(Self.garden, Self.garden(on: .owner), by: household)
      try Self.receive(Self.dig, Self.dig(on: .owner), by: household)
      try Self.receive(Self.garden, [.deleted: .bool(true)], at: 1, by: household)
      #expect(try household.open(.owner) == ["Dig"])
      #expect(try household.deleted(.owner).map(\.title) == ["Garden"])
      // The form then writes what it shows, so nothing that the task was given meanwhile comes back.
      try Self.receive(Self.dig, [.due: .string("2026-12-20")], at: 2, by: household)
      #expect(try household.task("Dig").due == nil)
      try household.edit("Dig") { $0.title = "Dig deep" }
      let record = try household.record("Dig deep")
      #expect(record.value(.project) == .null && record.value(.due) == .null)
      try household.restore(Self.garden)
      #expect(try household.tasks(of: "Garden").isEmpty)
    }
  }

  // Each with where the task goes, and what its own record then says.
  @Test func givesTasksTheListAndMarkOfTheirProject() throws {
    let own = FieldValue.id(Person.owner.id)
    let hidden: [FieldName: FieldValue] = [.markedPrivate: .bool(true), .assignedBy: own]
    // Moved to Sam's list by Sam, and by Alex.
    for mover in Person.allCases {
      try withHousehold { household, _ in
        let move: [FieldName: FieldValue] = [.assignedBy: .id(mover.id)]
        try Self.receive(Self.garden, Self.garden(on: .second, move), by: household)
        try Self.receive(Self.dig, Self.dig(on: .owner, [.notifyNow: .bool(true)]), by: household)
        #expect(try household.tasks(of: "Garden") == ["Dig"])
        #expect(try household.task("Dig").list == .second)
        try household.settleProjects()
        let assigner = mover == .owner ? Person.owner.id : nil
        #expect(try household.copy("Dig") == (Person.second.id, assigner, false))
        #expect(try !household.record("Dig").bool(.notifyNow))
        #expect(try household.store.read(household.unsettledProjects).isEmpty)
        #expect(try household.store.read(Outbox.summary).pendingEdits == 0)
      }
    }
    // Hidden by Alex, on another phone.
    try withHousehold { household, _ in
      try Self.receive(Self.garden, Self.garden(on: .owner, hidden), by: household)
      try Self.receive(Self.dig, Self.dig(on: .owner), by: household)
      #expect(try household.task("Dig").isPrivate)
      try household.settleProjects()
      #expect(try household.copy("Dig") == (Person.owner.id, nil, true))
      #expect(try household.store.read(household.unsettledProjects).isEmpty)
    }
    // One that Alex hid stays hidden, and so on the list beside the project that Sam sees.
    try withHousehold { household, _ in
      try Self.receive(Self.garden, Self.garden(on: .owner), by: household)
      try Self.receive(Self.dig, Self.dig(on: .owner, hidden), by: household)
      #expect(try household.open(.owner).sorted() == ["Dig", "Garden"])
      #expect(try household.task("Dig").isPrivate)
      #expect(try household.store.read(household.unsettledProjects).isEmpty)
    }
    // One that Sam assigned stays visible, and so on the list beside the project that Alex hid.
    try withHousehold { household, _ in
      let assignment: [FieldName: FieldValue] = [.assignedBy: .id(Person.second.id)]
      try Self.receive(Self.garden, Self.garden(on: .owner, hidden), by: household)
      try Self.receive(Self.dig, Self.dig(on: .owner, assignment), by: household)
      #expect(try household.open(.owner).sorted() == ["Dig", "Garden"])
      #expect(try household.store.read(household.unsettledProjects).isEmpty)
    }
  }
}

// A repeating project, whose turns clear its tasks and their items. It is Friday, December 25, 2026, at noon,
// when the first is due.
struct RepeatingProjectTests {
  // "Routine" with "Bathe", which has the items "Soap" and "Towel", then "Floss" and "Read".
  private func withRoutine(_ body: (Household, FakeTime) throws -> Void) throws {
    try withHousehold { household, time in
      try household.addProject("Routine", repeats: daily)
      try household.add("Bathe", in: "Routine", "Soap", "Towel")
      try household.add("Floss", in: "Routine")
      try household.add("Read", in: "Routine")
      time.advance(by: 60)
      try body(household, time)
    }
  }

  private let clear = ["Bathe (Soap, Towel)", "Floss", "Read"]

  @Test func eachTurnStartsWithNothingDone() throws {
    try withRoutine { household, time in
      try household.check("Soap", of: "Bathe")
      try household.complete("Floss")
      let done = try household.task("Floss")
      let first = "25, Bathe (Soap *, Towel), Floss *, Read"
      time.advance(by: 60)
      try household.complete("Routine")
      #expect(try household.tasks(of: "Routine") == clear)
      #expect(try household.history(of: "Routine") == [first])
      #expect(try household.task("Routine").history(in: losAngeles).first?.countLabel == "1 of 3")

      // Put back, each has what it had, and who did it, whatever was checked off since.
      try household.complete("Read")
      try household.check("Towel", of: "Bathe")
      try household.complete("Routine", false)
      #expect(try household.tasks(of: "Routine") == ["Bathe (Soap *, Towel)", "Floss *", "Read"])
      let floss = try household.task("Floss")
      #expect(floss.completedAt == done.completedAt && floss.completedBy == .owner)
      #expect(try household.history(of: "Routine").isEmpty)
      #expect(try household.record("Floss").turnChecks == TurnChecks())

      // So does each of several.
      try household.complete("Routine")
      try household.complete("Read")
      time.advance(by: 60)
      try household.complete("Routine")
      let second = "25, Bathe (Soap, Towel), Floss, Read *"
      #expect(try household.history(of: "Routine") == [second, first])
      try household.complete("Routine", false)
      #expect(try household.tasks(of: "Routine") == ["Bathe (Soap, Towel)", "Floss", "Read *"])
      try household.complete("Routine", false)
      #expect(try household.tasks(of: "Routine") == ["Bathe (Soap *, Towel)", "Floss *", "Read"])
    }
  }

  // One that was deleted starts its next turn like the rest, if someone puts it back.
  @Test func skippingATurnClearsItToo() throws {
    try withRoutine { household, _ in
      for title in ["Floss", "Read"] { try household.complete(title) }
      try household.check("Soap", of: "Bathe")
      let floss = try household.task("Floss").id
      try household.delete(floss)
      let routine = try household.task("Routine")
      let question = try #require(try household.skipQuestion(for: routine))
      #expect(question.message == "The next one is due tomorrow.")
      try household.skip(routine)
      #expect(try household.task("Routine").due == .day(Day(noon + 24 * hour, in: losAngeles)))
      #expect(try !household.task("Read").hasNext)
      try household.restore(floss)
      #expect(try household.tasks(of: "Routine") == clear)
      #expect(try household.history(of: "Routine").isEmpty)
    }
  }

  // One that was deleted by the time the turn was done has what it had then too.
  @Test func puttingBackFindsTheChecksOfADeletedTask() throws {
    try withRoutine { household, time in
      try household.complete("Floss")
      let floss = try household.task("Floss").id
      try household.delete(floss)
      time.advance(by: 60)
      try household.complete("Routine")
      time.advance(by: 60)
      try household.restore(floss)
      #expect(try household.tasks(of: "Routine") == clear)
      try household.complete("Routine", false)
      #expect(try household.tasks(of: "Routine") == ["Bathe (Soap, Towel)", "Floss *", "Read"])
    }
  }

  // The turns that nobody did, by whether each still had the task done as it ended.
  private static func passed(_ title: String, in household: Household) throws -> [Bool] {
    try household.record(title).turnChecks.ended.filter { $0.checked.isEmpty }
      .map { turn in
        #expect(turn.completer == (turn.completedAt == nil ? nil : .owner))
        return turn.completedAt != nil
      }
  }

  // What someone did in a turn stays with the task when the turn ends otherwise than done, for the server.
  @Test func aTurnThatNobodyDidKeepsWhoCompletedItsTasks() throws {
    try withRoutine { household, time in
      try household.complete("Floss")
      try household.complete("Read")
      time.advance(by: 60)
      try household.complete("Read", false)
      try household.skip(household.task("Routine"))
      #expect(try Self.passed("Floss", in: household) == [true])
      #expect(try Self.passed("Read", in: household) == [false])
      #expect(try Self.passed("Bathe", in: household) == [false])

      // It is on Saturday's turn by now, which makes way, as Sunday's then does.
      time.advance(by: 60)
      try household.complete("Floss")
      time.advance(by: 48 * hour)
      try household.complete("Floss")
      #expect(try Self.passed("Floss", in: household) == [true, true])
      time.advance(by: 24 * hour)
      try household.edit("Routine") { $0.due = .day(Day(noon + 240 * hour, in: losAngeles)) }
      #expect(try Self.passed("Floss", in: household) == [true, true, true])
      #expect(try household.tasks(of: "Routine") == clear)
      #expect(try Self.passed("Read", in: household) == [false, false])
    }
  }

  // However many turns nobody did meanwhile, each that was done still comes back.
  @Test func puttingBackFindsTheChecksPastTurnsThatNobodyDid() throws {
    try withRoutine { household, time in
      for title in ["Floss", "Read"] {
        try household.complete(title)
        time.advance(by: 60)
        try household.complete("Routine")
        time.advance(by: 60)
      }
      for _ in 0..<12 {
        try household.complete("Floss")
        time.advance(by: 60)
        try household.skip(household.task("Routine"))
        time.advance(by: 60)
      }
      #expect(try household.record("Floss").turnChecks.ended.count == 2 + 10)
      try household.complete("Routine", false)
      #expect(try household.tasks(of: "Routine") == ["Bathe (Soap, Towel)", "Floss", "Read *"])
      try household.complete("Routine", false)
      #expect(try household.tasks(of: "Routine") == ["Bathe (Soap, Towel)", "Floss *", "Read"])
    }
  }

  // Nothing is written as a missed turn makes way, and each of these edits would lose what tells of it.
  @Test(
    arguments: [
      "nothing", "complete", "check", "reword", "rename", "order", "move out", "delete", "add",
      "move", "date", "done", "skip",
    ]
  )
  func aTurnThatMadeWayStartsAgainAndShowsAsNotFinished(edit: String) throws {
    try withRoutine { household, time in
      try household.addProject("Garden")
      try household.check("Soap", of: "Bathe")
      try household.complete("Floss")
      let before = try household.record("Routine")
      time.advance(by: 24 * hour)
      let missed = "25 missed, Bathe (Soap *, Towel), Floss *, Read"
      #expect(try household.tasks(of: "Routine") == clear)
      #expect(try household.history(of: "Routine") == [missed])
      #expect(try household.task("Routine").historyLabel == "Done 0 times")
      #expect(try household.record("Routine") == before)

      var after = clear
      switch edit {
      case "complete":
        try household.complete("Floss")
        after[1] = "Floss *"
      case "check":
        try household.check("Soap", of: "Bathe")
        after[0] = "Bathe (Soap *, Towel)"
      case "reword":
        try household.edit("Bathe") { $0.checklist[0].text = "Suds" }
        after[0] = "Bathe (Suds, Towel)"
      case "rename":
        try household.edit("Floss") { $0.title = "Floss twice" }
        after[1] = "Floss twice"
      case "order":
        try household.move(household.task("Read").id, before: nil)
        try household.move(household.task("Floss").id, before: nil)
        after = [clear[0], "Read", "Floss"]
      case "move out":
        try household.put("Floss", in: "Garden")
        try household.put("Bathe", in: nil)
        after = ["Read"]
        // What was done of them was of the turn that made way.
        #expect(try household.tasks(of: "Garden") == ["Floss"])
        #expect(try household.task("Bathe").checklistLabel == "0 of 2")
      case "delete":
        try household.delete(household.task("Floss").id)
        after.remove(at: 1)
      case "add":
        try household.add("Walk", in: "Routine")
        after.append("Walk")
      case "move":
        try household.edit("Routine") { $0.list = .second }
      case "date":
        try household.edit("Routine") { $0.due = .day(Day(noon + 72 * hour, in: losAngeles)) }
      case "done":
        try household.complete("Routine")
      case "skip":
        try household.skip(household.task("Routine"))
      default: break
      }
      #expect(try household.tasks(of: "Routine") == after)
      let done = edit == "done" ? ["26, Bathe (Soap, Towel), Floss, Read"] : []
      #expect(try household.history(of: "Routine") == done + [missed])
    }
  }

  // What becomes of its tasks later changes nothing of either kind of entry.
  @Test func theHistoryKeepsTheTasksAsTheyWere() throws {
    try withRoutine { household, time in
      try household.check("Soap", of: "Bathe")
      try household.complete("Read")
      try household.complete("Routine")
      time.advance(by: 24 * hour)
      try household.complete("Floss")
      time.advance(by: 24 * hour)
      let entries = [
        "26 missed, Bathe (Soap, Towel), Floss *, Read", "25, Bathe (Soap *, Towel), Floss, Read *",
      ]
      try household.edit("Read") { $0.title = "Read a book" }
      try household.put("Floss", in: nil)
      try household.delete(household.task("Bathe").id)
      #expect(try household.tasks(of: "Routine") == ["Read a book"])
      #expect(try household.history(of: "Routine") == entries)
      try household.complete("Routine")
      #expect(try household.history(of: "Routine") == ["27, Read a book"] + entries)
    }
  }

  // The turn that was done has made way since, and what was checked off is of the one that took over.
  @Test func puttingBackATurnThatMadeWaySinceKeepsTheNextOnesChecks() throws {
    try withRoutine { household, time in
      try household.complete("Floss")
      try household.complete("Routine")
      try household.check("Soap", of: "Bathe")
      time.advance(by: 24 * hour)
      try household.complete("Read")
      try household.complete("Routine", false)
      #expect(try household.tasks(of: "Routine") == ["Bathe (Soap *, Towel)", "Floss", "Read *"])
      #expect(try household.history(of: "Routine").isEmpty)
      #expect(try household.task("Read").completedBy == .owner)
      time.advance(by: 24 * hour)
      #expect(try household.tasks(of: "Routine") == clear)
      #expect(
        try household.history(of: "Routine") == ["26 missed, Bathe (Soap *, Towel), Floss, Read *"]
      )
    }
  }

  // It was checked off before the turn that the project is on began.
  @Test func aTaskThatGoesIntoALaterTurnKeepsItsChecks() throws {
    try withRoutine { household, time in
      var draft = TaskDraft(list: .owner)
      (draft.title, draft.checklist) = ("Pack", [.init(text: "Socks"), .init(text: "Hats")])
      try household.add(draft)
      try household.check("Socks", of: "Pack")
      time.advance(by: 24 * hour)
      try household.put("Pack", in: "Routine")
      #expect(try household.tasks(of: "Routine") == clear + ["Pack (Socks *, Hats)"])
      // It wasn't there for the turn before.
      #expect(try household.history(of: "Routine").isEmpty)
      time.advance(by: 24 * hour)
      #expect(
        try household.history(of: "Routine")
          == ["26 missed, Bathe (Soap, Towel), Floss, Read, Pack (Socks *, Hats)"]
      )
    }
  }

  @Test func aNotificationsDoneCountsForTheTurn() throws {
    try withRoutine { household, time in
      try household.complete("Floss")
      let (floss, routine) = (try household.task("Floss").id, try household.task("Routine").id)
      func isCurrent(_ id: UUID) throws -> Bool {
        let notification = NotificationContent(category: .assigned, task: id)
        return try household.store.read { try household.isCurrent(notification, in: $0) }
      }
      #expect(try !isCurrent(floss))
      #expect(try !household.perform(.done, on: floss))
      time.advance(by: 24 * hour)
      #expect(try isCurrent(floss))
      #expect(try household.perform(.done, on: floss))
      #expect(try household.tasks(of: "Routine") == ["Bathe (Soap, Towel)", "Floss *", "Read"])
      #expect(
        try household.history(of: "Routine") == ["25 missed, Bathe (Soap, Towel), Floss *, Read"]
      )
      #expect(try household.perform(.done, on: routine))
      #expect(try household.tasks(of: "Routine") == clear)
      // Its tasks go with it.
      try household.delete(routine)
      #expect(try !isCurrent(floss))
      #expect(try !household.perform(.done, on: floss))
    }
  }
}

// The form and the screen of a project, on a phone that Alex uses.
@MainActor
struct ProjectModelTests {
  private func opened(_ household: Household) -> ListModel {
    let model = ListModel(household: household, viewer: Viewer(person: .owner, names: testNames))
    model.start()
    return model
  }

  @Test func opensAProjectAndAddsToIt() throws {
    try withHousehold { household, _ in
      let model = opened(household)
      model.add()
      var form = try #require(model.form)
      #expect(form.canChooseKind && form.title == "New Task")
      form.draft.isProject = true
      form.draft.title = "Garden"
      #expect(form.title == "New Project" && form.canBePrivate)
      form.save()
      model.timeChanged()

      model.open(try #require(model.list?.open.first))
      #expect(model.form == nil && model.project?.title == "Garden")
      for title in ["Dig", "Weed"] {
        model.add()
        form = try #require(model.form)
        #expect(!form.canChooseKind && form.isInProject && form.placeLabel == "Garden")
        #expect(!form.canBePrivate && !form.assigns && !form.hasChanges)
        form.draft.title = title
        form.save()
        model.timeChanged()
      }
      #expect(model.project?.tasks.map(\.title) == ["Dig", "Weed"])

      let tasks = try #require(model.project?.tasks)
      #expect(model.moves(of: tasks[0]) == [.down, .toBottom])
      model.move(tasks[0], .down)
      #expect(model.project?.tasks.map(\.title) == ["Weed", "Dig"])
      model.moveTask(at: [1], to: 0, among: try #require(model.project?.tasks))
      #expect(model.project?.tasks.map(\.title) == ["Dig", "Weed"])

      // Its own form, where it can go only onto a list.
      model.edit(try #require(model.project))
      form = try #require(model.form)
      #expect(form.title == "Edit Project" && !form.canChooseKind)
      #expect(form.lists.map(\.projects) == [[], []])
      form.delete()
      model.timeChanged()
      #expect(model.project == nil && model.path.isEmpty)
    }
  }

  @Test func theFormOffersTheProjectsThatATaskFitsIn() throws {
    try withHousehold { household, _ in
      try household.addProject("Garden", "Dig")
      try household.addProject("Gifts", isPrivate: true)
      try household.addProject("Kitchen", to: .second)
      try household.addProject("Done", "Old")
      try household.complete("Done")
      try household.add("Dishes")
      try household.receiveAssigned("Ice")
      let model = opened(household)
      @MainActor func offered(for title: String) throws -> [[String]] {
        model.form = nil
        model.open(try household.task(title))
        return try #require(model.form).lists.map { $0.projects.map(\.title) }
      }
      #expect(try offered(for: "Dishes") == [["Gifts", "Garden"], ["Kitchen"]])
      // Nothing hides a task from whoever assigned it.
      #expect(try offered(for: "Ice") == [["Garden"], ["Kitchen"]])
      // One in a project that is done can stay there.
      #expect(try offered(for: "Old") == [["Gifts", "Garden", "Done"], ["Kitchen"]])
      #expect(model.form?.placeLabel == "Done" && model.form?.hasChanges == false)
    }
  }

  // The dates come back while the form is open, and go once it is saved.
  @Test func pickingAProjectHidesTheDates() throws {
    try withHousehold { household, _ in
      try household.addProject("Garden")
      try household.addProject("Kitchen", to: .second)
      try household.add("Dishes", due: day("2026-12-25"), isPrivate: true)
      let model = opened(household)
      model.open(try household.task("Dishes"))
      let form = try #require(model.form)
      form.draft.repeats = daily
      form.place = .project(try household.task("Kitchen").id)
      #expect(form.isInProject && form.assigns && form.becomesVisible)
      form.place = .project(try household.task("Garden").id)
      #expect(!form.assigns && form.becomesVisible && !form.canBePrivate)
      form.place = .list(.owner)
      #expect(!form.isInProject && !form.becomesVisible && form.canBePrivate)
      #expect(form.hasDueDate && form.draft.repeats == daily)
      form.place = .project(try household.task("Garden").id)
      form.save()
      let dishes = try household.task("Dishes")
      #expect(dishes.project?.title == "Garden" && dishes.due == nil && !dishes.isPrivate)
    }
  }

  // While a list is picked, the form offers Private, which says nothing of the task once it stays in its
  // project after all.
  @Test func aTaskThatStaysInItsProjectKeepsThatsMark() throws {
    for isPrivate in [true, false] {
      try withHousehold { household, _ in
        try household.addProject("Garden", "Dig", isPrivate: isPrivate)
        let before = try household.record("Dig")
        let model = opened(household)
        model.open(try household.task("Dig"))
        let form = try #require(model.form)
        form.place = .list(.owner)
        #expect(form.canBePrivate && form.draft.isPrivate == isPrivate)
        form.draft.isPrivate = !isPrivate
        form.place = .project(try household.task("Garden").id)
        #expect(!form.hasChanges)
        form.save()
        #expect(try household.record("Dig") == before)
      }
    }
  }

  // As when Sam deletes it.
  @Test func aProjectThatGoesLeavesTheFormOnItsList() throws {
    try withHousehold { household, _ in
      try household.addProject("Garden")
      try household.add("Dishes")
      let garden = try household.task("Garden")
      let model = opened(household)
      model.open(try household.task("Dishes"))
      model.form?.place = .project(garden.id)
      model.delete(garden)
      #expect(model.form?.place == .list(.owner) && model.form?.hasChanges == false)
    }
  }

  // As when a notification's Done completes it. What was to be hidden in it stays hidden.
  @Test func aPrivateProjectThatGoesLeavesTheFormsTaskPrivate() throws {
    for isPrivate in [true, false] {
      try withHousehold { household, _ in
        try household.addProject("Garden", isPrivate: isPrivate)
        try household.add("Dishes")
        let garden = try household.task("Garden")
        let model = opened(household)
        model.open(garden)
        model.add()
        var form = try #require(model.form)
        form.draft.title = "Dig"
        model.setCompleted(garden, true)
        #expect(form.place == .list(.owner) && form.canBePrivate)
        form.save()
        #expect(try household.task("Dig").isPrivate == isPrivate)

        model.setCompleted(try household.task("Garden"), false)
        model.open(try household.task("Dishes"))
        form = try #require(model.form)
        form.place = .project(garden.id)
        model.setCompleted(try household.task("Garden"), true)
        form.save()
        #expect(try household.task("Dishes").isPrivate == isPrivate)
      }
    }
  }

  @Test func aProjectWithATaskFromTheOtherPersonCanNotBePrivate() throws {
    try withHousehold { household, _ in
      try household.addProject("Garden", "Dig")
      let model = opened(household)
      let garden = try household.task("Garden")
      model.edit(garden)
      #expect(model.form?.canBePrivate == true)
      model.form = nil
      try household.receiveAssigned("Ice", [.project: .id(garden.id)])
      model.edit(try household.task("Garden"))
      #expect(model.form?.canBePrivate == false)
    }
  }

  @Test func aNotificationOpensATaskInItsProject() throws {
    try withHousehold { household, _ in
      try household.addProject("Kitchen", "Paint", to: .second)
      let model = opened(household)
      model.open(try household.task("Paint").id)
      #expect(model.person == .second && model.project?.title == "Kitchen")
      #expect(model.form?.draft.title == "Paint")
      try household.add("Dishes")
      model.timeChanged()
      model.open(try household.task("Dishes").id)
      #expect(model.person == .owner && model.project == nil)
      #expect(model.form?.draft.title == "Dishes")
      model.open(try household.task("Kitchen").id)
      #expect(model.form == nil && model.project?.title == "Kitchen")
    }
  }

  @Test func theQuestionSaysThatTheTasksGoToo() throws {
    try withHousehold { household, _ in
      try household.addProject("Garden", "Dig", "Weed")
      try household.addProject("Gifts", "Wrap", isPrivate: true)
      try household.addProject("Shed")
      try household.addProject("Routine", "Floss", repeats: daily)
      for (title, message) in [
        ("Garden", "Its 2 tasks go with it. Either of you can put them all back for 30 days."),
        ("Gifts", "Its task goes with it. You can put them all back for 30 days."),
        ("Shed", "Either of you can put it back for 30 days."),
        (
          "Routine",
          "No more will come. Its task goes with it. "
            + "Either of you can put them all back for 30 days."
        ),
      ] {
        let question = try household.deletion(of: household.task(title))
        #expect(question.message == message)
        #expect(question.button == "Delete Project")
      }
    }
  }
}
