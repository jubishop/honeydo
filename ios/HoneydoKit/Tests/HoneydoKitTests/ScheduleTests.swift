import AppSync
import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync
import Synchronization
import Testing

@testable import HoneydoKit

private let kitchen = "Clean the kitchen"
private let bathroom = "Clean the bathroom"
private let dayLength: TimeInterval = 86_400

extension Household {
  // Two chores that take turns, each 3 days after the other.
  fileprivate func addCircle() throws {
    try add(bathroom)
    try add(kitchen)
    try schedule(bathroom, after: kitchen)
    try pick(record(kitchen).templateID, for: template(bathroom))
  }

  fileprivate func check(_ title: String) throws { try setCompleted(task(title).id, true) }

  // Puts the one that Completed shows back.
  fileprivate func putBack(_ title: String) throws {
    let done = try #require(try list(.owner).completed.first { $0.title == title })
    try setCompleted(done.id, false)
  }

  fileprivate func add(_ title: String, in project: UUID) throws {
    var draft = TaskDraft(list: .owner)
    (draft.title, draft.project) = (title, project)
    try add(draft)
  }

  fileprivate func rows() throws -> [String] { try open(.owner) + waiting() }

  // Every record of a type, by its ID.
  fileprivate func records(_ type: RecordType) throws -> [UUID: SyncRecord] {
    let records = try store.read { try RecordColumns.fetchAll(type, in: $0) }
    return Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) })
  }
}

// Tasks whose check-off schedules another, from a pick to the entries that come of it.
struct ScheduleTests {
  @Test func pickingATaskMakesATemplateAndMovesNothing() throws {
    try withHousehold { household, _ in
      try household.add(bathroom, note: "Under the sink")
      try household.add(kitchen)
      let before = try household.records(.task)
      try household.schedule(bathroom, after: kitchen)
      #expect(try household.open(.owner) == [kitchen, bathroom])
      #expect(try household.waiting() == ["\(bathroom): 3 days after \(kitchen)"])
      #expect(
        try household.records(.task)[household.task(bathroom).id]
          == before.values.first {
            $0.string(.title) == bathroom
          }
      )
      let template = try household.template(bathroom)
      #expect(template.note == "Under the sink")
      #expect(template.isTemplate && !template.hasNext)
      // It notifies nobody and is in no badge.
      #expect(try household.store.read(household.dueCount) == 0)
    }
  }

  // The new date is a start, with a due date as long after it as the template says.
  @Test func checkingOffMakesTheNextEntry() throws {
    try withHousehold { household, time in
      try household.add(bathroom, start: day("2026-12-20"), due: day("2026-12-22"))
      try household.add(kitchen)
      try household.schedule(bathroom, after: kitchen)
      let last = try household.task(bathroom)
      let template = try household.records(.template)
      try household.check(kitchen)

      let entry = try #require(try household.list(.owner).upcoming.first)
      #expect(entry.title == bathroom)
      #expect(try entry.start == day("2026-12-28") && entry.due == day("2026-12-30"))
      // The one still to do stays beside it, as it was, and so does the template.
      #expect(try household.list(.owner).open.map(\.id) == [last.id])
      #expect(try household.records(.template) == template)
      #expect(try household.completed(.owner) == [kitchen])
      // Nothing leads to the bathroom any more.
      #expect(try household.waiting() == [bathroom])

      time.advance(by: 3 * dayLength)
      #expect(try household.open(.owner) == [bathroom, bathroom])
      #expect(try household.list(.owner).open.first?.id == entry.id)
    }
  }

  // It has no start, so it goes on the list right away.
  @Test func oneWithOnlyADueDateIsOnTheListAtOnce() throws {
    try withHousehold { household, _ in
      try household.add(bathroom, due: day("2026-12-26"))
      try household.add(kitchen)
      try household.schedule(bathroom, after: kitchen)
      #expect(try household.waiting() == ["\(bathroom): Due 3 days after \(kitchen)"])
      try household.delete(household.task(bathroom).id)
      try household.check(kitchen)
      let entry = try household.task(bathroom)
      #expect(try household.open(.owner) == [bathroom])
      #expect(try entry.start == nil && entry.due == day("2026-12-28"))
    }
  }

  // The kitchen, the bathroom three days later, and the kitchen three days after that.
  @Test func aCircleOfTwoGoesAround() throws {
    try withHousehold { household, time in
      try household.addCircle()
      try household.delete(household.task(bathroom).id)
      #expect(
        try household.waiting() == [
          "\(bathroom): 3 days after \(kitchen)", "\(kitchen): 3 days after \(bathroom)",
        ]
      )
      var titles = [kitchen, bathroom]
      for _ in 1...5 {
        #expect(try household.open(.owner) == [titles[0]])
        try household.check(titles[0])
        #expect(try household.open(.owner).isEmpty)
        #expect(
          try household.waiting() == [
            titles[1], "\(titles[0]): 3 days after \(titles[1])",
            "\(titles[1]): 3 days after \(titles[0])",
          ]
        )
        time.advance(by: 3 * dayLength)
        titles.reverse()
      }
      #expect(try household.completed(.owner) == [titles[1], titles[0]])
      #expect(try household.task(titles[0]).timesDone.count == 2)
      #expect(try household.template(titles[1]).timesDone.count == 3)
    }
  }

  @Test func aCircleOfThreeGoesAround() throws {
    try withHousehold { household, time in
      let chores = ["Hall", "Oven", "Windows"]
      for title in chores { try household.add(title) }
      try household.schedule("Oven", after: "Hall", days: 1)
      try household.pick(
        household.record("Windows").templateID,
        for: household.template("Oven"),
        days: 2
      )
      try household.pick(
        household.record("Hall").templateID,
        for: household.template("Windows"),
        days: 4
      )
      for title in ["Oven", "Windows"] { try household.delete(household.task(title).id) }
      #expect(
        try household.waiting() == [
          "Oven: 1 day after Hall", "Windows: 2 days after Oven", "Hall: 4 days after Windows",
        ]
      )
      for (title, days) in [("Hall", 1), ("Oven", 2), ("Windows", 4), ("Hall", 1), ("Oven", 2)] {
        #expect(try household.open(.owner) == [title])
        try household.check(title)
        time.advance(by: Double(days) * dayLength)
      }
      #expect(try household.open(.owner) == ["Windows"])
      #expect(try household.list(.owner).templates.count == 3)
    }
  }

  // Deleting the entry in the middle leaves the templates, which the first one still leads to.
  @Test func aChainEndsAfterItsLast() throws {
    try withHousehold { household, time in
      for title in ["Hall", "Oven", "Windows"] { try household.add(title) }
      try household.schedule("Oven", after: "Hall")
      try household.pick(household.record("Windows").templateID, for: household.template("Oven"))
      for title in ["Oven", "Windows"] { try household.delete(household.task(title).id) }
      #expect(try household.waiting().count == 2)
      for title in ["Hall", "Oven", "Windows"] {
        try household.check(title)
        time.advance(by: 3 * dayLength)
      }
      #expect(try household.rows().isEmpty)
      #expect(try household.completed(.owner) == ["Windows", "Oven", "Hall"])
      #expect(try household.list(.owner).templates.isEmpty)
    }
  }

  // They share nothing: what one becomes changes nothing of the other.
  @Test func anEntryAndItsTemplateChangeApart() throws {
    try withHousehold { household, _ in
      try household.addCircle()
      let templates = try household.records(.template)
      try household.edit(bathroom) {
        $0.title = "Bath"
        $0.note = "Tiles"
        $0.due = .day(.that)
        $0.checklist = [.init(text: "Mirror")]
      }
      try household.schedule("Bath", after: kitchen, days: 5)
      #expect(try household.records(.template) == templates)
      // Renamed, it is still an entry of the same task, and the row has the template's title.
      #expect(try household.task("Bath").comesAgain?.wait.label == "5 days after \(kitchen)")
      #expect(try household.waiting().contains("\(bathroom): 5 days after \(kitchen)"))

      let template = try household.template(bathroom)
      let entry = try household.record("Bath")
      let opened = try household.draft(of: template)
      var draft = opened
      draft.title = "Scrub the bathroom"
      draft.due = .day(Day.that.adding(days: 1))
      draft.checklist = [.init(text: "Sink")]
      try household.save(draft, over: opened, to: template.id)
      #expect(try household.record("Bath") == entry)

      try household.check(kitchen)
      let made = try household.task("Scrub the bathroom")
      #expect(try made.start == day("2026-12-30") && made.due == day("2026-12-31"))
      #expect(made.checklist.map(\.text) == ["Sink"])
      #expect(try household.task("Bath").checklist.map(\.text) == ["Mirror"])
    }
  }

  @Test func aNewPickCountsFromThenOn() throws {
    try withHousehold { household, _ in
      try household.add("Hall")
      try household.add(bathroom)
      try household.add(kitchen)
      try household.schedule(bathroom, after: kitchen)
      try household.schedule("Hall", after: kitchen, days: 1)
      #expect(try household.waiting() == ["Hall: 1 day after \(kitchen)"])
      #expect(try household.task(bathroom).comesAgain == nil)
      try household.check(kitchen)
      #expect(try household.waiting() == ["Hall"])
    }
  }

  // Each entry that is checked off makes one, though both have the same template.
  @Test func twoEntriesAtOnceEachMakeOne() throws {
    try withHousehold { household, _ in
      try household.addCircle()
      try household.pick(
        household.record(kitchen).templateID,
        for: household.task(bathroom),
        days: 2
      )
      // The rows for the entry and for the template differ in their days.
      #expect(
        try household.waiting() == [
          "\(kitchen): 2 days after \(bathroom)", "\(bathroom): 3 days after \(kitchen)",
          "\(kitchen): 3 days after \(bathroom)",
        ]
      )
      try household.check(kitchen)
      try household.check(bathroom)
      #expect(try household.upcoming(.owner) == [kitchen, bathroom])
      #expect(try household.list(.owner).templates.count == 2)
    }
  }

  // With nothing left to do that leads to them, both templates end, and one put back revives them.
  @Test func templatesLastWhileAnEntryLeadsToThem() throws {
    try withHousehold { household, _ in
      try household.addCircle()
      let templates = try household.records(.template)
      try household.delete(household.task(bathroom).id)
      #expect(try household.waiting().count == 2)
      try household.delete(household.task(kitchen).id)
      #expect(try household.rows().isEmpty)
      let deleted = try household.deleted(.owner).map(\.id)
      #expect(deleted.count == 2)

      // The bathroom's own pick was never set, so it alone leads nowhere.
      try household.restore(deleted[1])
      #expect(try household.rows() == [bathroom])
      try household.restore(deleted[0])
      #expect(try household.waiting().count == 2)
      #expect(try household.records(.template) == templates)
      try household.check(kitchen)
      #expect(try household.upcoming(.owner) == [bathroom])
    }
  }

  // By the soonest day that each could come, among the tasks with dates.
  @Test func upcomingGoesInTheOrderThingsCome() throws {
    try withHousehold { household, _ in
      try household.addCircle()
      let both = ["\(bathroom): 3 days after \(kitchen)", "\(kitchen): 3 days after \(bathroom)"]
      #expect(try household.waiting() == both)
      try household.add("Trip", start: day("2026-12-27"))
      try household.add("Party", start: day("2026-12-28"))
      try household.add("Taxes", start: day("2026-12-30"))
      // The bathroom could come on the 28th and the kitchen on the 31st.
      #expect(try household.waiting() == ["Trip", "Party", both[0], "Taxes", both[1]])
      // With the bathroom to do as well, the kitchen could come on the 28th too, after the bathroom, whose
      // entry is lower on the list.
      try household.pick(household.record(kitchen).templateID, for: household.task(bathroom))
      #expect(try household.waiting() == ["Trip", "Party", both[0], both[1], "Taxes"])

      // Waiting to start, the kitchen can be checked off on the 29th at the soonest.
      try household.pick(nil, for: household.task(bathroom))
      try household.edit(kitchen) { $0.start = Day("2026-12-29").map(Due.day) }
      #expect(try household.waiting() == ["Trip", "Party", kitchen, "Taxes", both[0], both[1]])
    }
  }

  // It comes the day of the check-off.
  @Test func upcomingHasOneWithOnlyADueDateFirst() throws {
    try withHousehold { household, _ in
      try household.add("Hall")
      try household.add(bathroom, due: day("2026-12-25"))
      try household.add(kitchen)
      try household.add("Trip", start: day("2026-12-26"))
      try household.schedule(bathroom, after: kitchen)
      try household.pick(
        household.record("Hall").templateID,
        for: household.template(bathroom),
        days: 1
      )
      #expect(
        try household.waiting() == [
          "\(bathroom): Due 3 days after \(kitchen)", "Trip", "Hall: 1 day after \(bathroom)",
        ]
      )
    }
  }

  // The one that checking off made goes, and the next check-off makes another.
  @Test func puttingBackTakesBackTheEntryItMade() throws {
    try withHousehold { household, time in
      try household.addCircle()
      try household.delete(household.task(bathroom).id)
      let before = try household.rows()
      try household.check(kitchen)
      let made = try #require(try household.list(.owner).upcoming.first)
      try household.putBack(kitchen)
      #expect(try household.rows() == before)
      #expect(try household.completed(.owner).isEmpty)
      // It isn't among those that someone deleted.
      #expect(try household.deleted(.owner).map(\.title) == [bathroom])

      time.advance(by: dayLength)
      try household.check(kitchen)
      let next = try #require(try household.list(.owner).upcoming.first)
      #expect(try next.id != made.id && next.start == day("2026-12-29"))
      #expect(try household.upcoming(.owner) == [bathroom])
    }
  }

  @Test(arguments: ["changed", "done", "skipped", "deleted"])
  func puttingBackLeavesAnEntryThatSomeoneTouched(how: String) throws {
    try withHousehold { household, _ in
      try household.addCircle()
      try household.delete(household.task(bathroom).id)
      try household.check(kitchen)
      let made = try #require(try household.list(.owner).upcoming.first)
      switch how {
      case "changed": try household.edit(bathroom) { $0.note = "Tiles" }
      case "done": try household.check(bathroom)
      case "skipped": try household.skip(made)
      default: try household.delete(made.id)
      }
      let record = try household.records(.task)[made.id]
      try household.putBack(kitchen)
      #expect(try household.records(.task)[made.id] == record)
      #expect(try household.open(.owner) == [kitchen])
    }
  }

  // A task that is moved out of a project's entry changes that, whatever becomes of its template since: hiding what
  // schedules it cuts the entry from it, and someone can delete the task from it.
  @Test(arguments: ["nothing", "hidden", "deleted"])
  func puttingBackLeavesAnEntryThatATaskLeft(since: String) throws {
    try withHousehold { household, time in
      try household.add(kitchen)
      var draft = TaskDraft(list: .owner)
      (draft.title, draft.isProject) = ("Garden", true)
      try household.add(draft)
      let garden = try household.task("Garden").id
      for title in ["Weed", "Water"] { try household.add(title, in: garden) }
      try household.schedule("Garden", after: kitchen)
      let water = try #require(try household.template("Garden").tasks.last).id
      try household.delete(garden)
      try household.check(kitchen)
      let entry = try #require(try household.list(.owner).upcoming.first).id
      time.advance(by: 60)
      try household.edit("Water") { $0.project = nil }
      switch since {
      case "hidden":
        try household.edit(kitchen) { $0.isPrivate = true }
        #expect(try household.records(.task)[entry]?.value(.template) == .null)
      case "deleted": try household.delete(water)
      default: break
      }

      try household.putBack(kitchen)
      let left = try household.list(.owner).upcoming
      #expect(left.map(\.id) == [entry] && left.first?.tasks.map(\.title) == ["Weed"])
      #expect(try household.open(.owner) == ["Water", kitchen])

      // As with any other that stays, the next check-off makes another.
      try household.check(kitchen)
      let next = try household.list(.owner).upcoming.filter { $0.id != entry }
      #expect(next.map(\.title) == ["Garden"])
      #expect(next.first?.tasks.count == (since == "deleted" ? 1 : 2))
    }
  }

  // Deleting a task from a project's entry changes that, also once nobody can put the task back any more.
  @Test(arguments: [1, 31])
  func puttingBackLeavesAnEntryThatATaskWasDeletedFrom(daysBefore: Int) throws {
    try withHousehold { household, time in
      try household.add(kitchen)
      var draft = TaskDraft(list: .owner)
      (draft.title, draft.isProject) = ("Garden", true)
      try household.add(draft)
      let garden = try household.task("Garden").id
      for title in ["Weed", "Water"] { try household.add(title, in: garden) }
      try household.schedule("Garden", after: kitchen, days: 90)
      try household.delete(garden)
      try household.check(kitchen)
      let entry = try #require(try household.list(.owner).upcoming.first)
      try household.delete(#require(entry.tasks.last).id)
      time.advance(by: Double(daysBefore) * dayLength)

      try household.putBack(kitchen)
      let left = try household.list(.owner).upcoming
      #expect(left.map(\.id) == [entry.id] && left.first?.tasks.map(\.title) == ["Weed"])
    }
  }

  // Every phone asks this of each entry that was taken back whenever anything changes, so more templates make for no
  // more reads.
  @Test func moreTemplatesTakeNoMoreReads() throws {
    try withHousehold { household, _ in
      func addProject(_ title: String, of tasks: [String], after picker: String) throws {
        try household.add(picker)
        var draft = TaskDraft(list: .owner)
        (draft.title, draft.isProject) = (title, true)
        try household.add(draft)
        for task in tasks { try household.add(task, in: household.task(title).id) }
        try household.schedule(title, after: picker)
        try household.delete(household.task(title).id)
      }
      try addProject("Garden", of: ["Weed", "Water"], after: kitchen)
      try household.check(kitchen)
      let entry = try #require(try household.list(.owner).upcoming.first).id
      func reads() throws -> Int {
        try household.store.read { db in
          let held = try #require(try household.fetchTask(entry, in: db))
          let count = Mutex(0)
          db.trace { _ in count.withLock { $0 += 1 } }
          defer { db.trace(options: []) }
          let isAsMade = try household.isAsMade(held, in: db)
          #expect(isAsMade)
          return count.withLock(\.self)
        }
      }
      let before = try reads()
      try addProject("Shed", of: ["Sweep", "Sort", "Oil"], after: bathroom)
      #expect(try reads() == before)
    }
  }

  // A drag isn't a change to the task.
  @Test func puttingBackTakesAnEntryThatWasDragged() throws {
    try withHousehold { household, _ in
      try household.add(bathroom, due: day("2026-12-25"))
      try household.add(kitchen)
      try household.add("Taxes")
      try household.schedule(bathroom, after: kitchen)
      try household.delete(household.task(bathroom).id)
      try household.check(kitchen)
      #expect(try household.open(.owner) == [bathroom, "Taxes"])
      try household.move(household.task(bathroom).id, before: nil)
      try household.putBack(kitchen)
      #expect(try household.open(.owner) == ["Taxes", kitchen])
    }
  }

  // Its own list, who assigned it, and every switch come from the template.
  @Test func anEntryHasAllThatItsTemplateHas() throws {
    try withHousehold { household, _ in
      try household.receiveAssigned(
        "Gutters",
        [
          .note: .string("Ladder"), .notifyWhenDone: .bool(true), .notifyNow: .bool(true),
          .start: .integer(milliseconds(noon - 3 * hour)), .notifyWhenStarts: .bool(true),
          .notifyAt: .integer(milliseconds(noon - 27 * hour)), .remindEvery: everyTwoHours.value,
        ]
      )
      try household.add(kitchen)
      try household.edit("Gutters") { $0.checklist = [.init(text: "Front"), .init(text: "Back")] }
      let front = try #require(try household.task("Gutters").checklist.first)
      try household.setChecked(front.id, of: household.task("Gutters").id, true)
      try household.schedule("Gutters", after: kitchen, days: 1)
      try household.delete(household.task("Gutters").id)
      try household.check(kitchen)

      let entry = try household.task("Gutters")
      #expect(entry.note == "Ladder" && entry.assignedBy == .second)
      #expect(entry.start == Due(at: noon + 21 * hour))
      #expect(entry.notifyAt == milliseconds(noon - 3 * hour))
      #expect(entry.remindEvery == everyTwoHours)
      #expect(entry.checklist.map(\.text) == ["Front", "Back"])
      #expect(!entry.checklist.contains(where: { $0.isChecked }))
      let record = try household.record("Gutters")
      #expect(record.bool(.notifyWhenStarts) && record.bool(.notifyWhenDone))
      #expect(record.fields[.notifyNow] == nil)
    }
  }

  // Whoever assigned the project, each task in it has its own assigner, or none.
  @Test(arguments: [false, true])
  func aProjectsTasksKeepWhoAssignedThem(isSams: Bool) throws {
    try withHousehold { household, time in
      if isSams {
        try household.receiveAssigned("Garden", [.isProject: .bool(true)])
      } else {
        var draft = TaskDraft(list: .owner)
        (draft.title, draft.isProject) = ("Garden", true)
        try household.add(draft)
      }
      let garden = try household.task("Garden").id
      try household.add("Weed", in: garden)
      try household.receiveAssigned("Water", [.project: .id(garden)])
      try household.add(kitchen)
      try household.schedule("Garden", after: kitchen)
      func assigners(_ project: TaskItem) -> [String: Person?] {
        #expect(project.assignedBy == (isSams ? .second : nil))
        return Dictionary(uniqueKeysWithValues: project.tasks.map { ($0.title, $0.assignedBy) })
      }
      #expect(try assigners(household.template("Garden")) == ["Weed": nil, "Water": .second])

      // The template ends, and is made anew from what the project has by then.
      try household.delete(household.task(kitchen).id)
      #expect(try household.waiting().isEmpty)
      time.advance(by: 3600)
      try household.receiveAssigned("Prune", [.project: .id(garden)])
      try household.add("Sweep")
      try household.schedule("Garden", after: "Sweep")
      let all: [String: Person?] = ["Weed": nil, "Water": .second, "Prune": .second]
      #expect(try assigners(household.template("Garden")) == all)
      try household.check("Sweep")
      #expect(try assigners(#require(household.list(.owner).upcoming.first)) == all)
    }
  }

  @Test func aProjectsEntriesHaveCopiesOfItsTasks() throws {
    try withHousehold { household, time in
      try household.add(kitchen)
      var draft = TaskDraft(list: .owner)
      (draft.title, draft.isProject) = ("Garden", true)
      try household.add(draft)
      let garden = try household.task("Garden").id
      for title in ["Weed", "Water"] { try household.add(title, in: garden) }
      try household.setCompleted(household.task("Weed").id, true)
      try household.schedule("Garden", after: kitchen)

      let template = try household.template("Garden")
      #expect(template.isProject && template.tasks.map(\.title) == ["Weed", "Water"])
      #expect(!template.tasks.contains(where: { $0.isCompleted }))
      #expect(try household.task("Garden").tasks.map(\.isCompleted) == [true, false])

      // Its tasks can be added to, changed, ordered, and deleted, which leaves the entry alone.
      try household.add("Prune", in: template.id)
      let water = try #require(template.tasks.last)
      let opened = try household.draft(of: water)
      var changed = opened
      changed.title = "Water the beds"
      try household.save(changed, over: opened, to: water.id)
      try household.move(water.id, before: template.tasks[0].id)
      try household.delete(template.tasks[0].id)
      #expect(
        try household.template("Garden").tasks.map(\.title) == ["Water the beds", "Prune"]
      )
      #expect(try household.task("Garden").tasks.map(\.title) == ["Weed", "Water"])
      let weed = try #require(try household.deleted(.owner).first)
      #expect(weed.title == "Weed" && weed.project == "Garden")
      try household.restore(weed.id)
      #expect(try household.template("Garden").tasks.count == 3)

      try household.check(kitchen)
      let entry = try #require(try household.list(.owner).upcoming.first)
      #expect(entry.tasks.map(\.title) == ["Water the beds", "Weed", "Prune"])
      #expect(Set(entry.tasks.map(\.id)).isDisjoint(with: template.tasks.map(\.id)))
      #expect(try entry.start == day("2026-12-28"))

      // Putting it back takes the whole of the untouched project, and none that someone began.
      try household.putBack(kitchen)
      #expect(try household.upcoming(.owner).isEmpty)
      try household.check(kitchen)
      time.advance(by: 3 * dayLength)
      let next = try #require(try household.list(.owner).open.first)
      try household.setCompleted(next.tasks[0].id, true)
      try household.putBack(kitchen)
      #expect(try household.open(.owner).contains("Garden"))
      #expect(try household.list(.owner).open.contains { $0.id == next.id })
    }
  }
}

// What a template is made from, and what becomes of one that ended.
struct TemplateMakingTests {
  @Test(arguments: [false, true])
  func startsAnUndatedTask(isDone: Bool) throws {
    try withHousehold { household, _ in
      try household.add(bathroom)
      try household.add(kitchen)
      if isDone { try household.check(bathroom) }
      try household.pick(household.record(bathroom).templateID, for: household.task(kitchen))
      let template = try household.template(bathroom)
      #expect(template.start == .day(.that) && template.due == nil)
      #expect(!template.isCompleted)
    }
  }

  // A repeat of its own would start again with each check-off.
  @Test func leavesOutARepeatOfItsOwn() throws {
    try withHousehold { household, _ in
      var draft = TaskDraft(list: .owner)
      (draft.title, draft.due) = (bathroom, try day("2026-12-26"))
      draft.repeats = RepeatRule(every: 1, .done(.week), zone: losAngeles.timeZone.identifier)
      try household.add(draft)
      try household.add(kitchen)
      try household.schedule(bathroom, after: kitchen)
      #expect(try household.template(bathroom).repeats == nil)
      #expect(try household.task(bathroom).repeats != nil)
      try household.check(kitchen)
      let made = try household.list(.owner).open
        .filter { $0.title == bathroom && $0.repeats == nil }
      #expect(try made.map(\.due) == [day("2026-12-28")])
    }
  }

  // The one still to do that was made last, or with none to do, the last one made.
  @Test func isMadeFromTheLastOneToDo() throws {
    try withHousehold { household, time in
      try household.add(bathroom)
      try household.add(kitchen)
      try household.schedule(bathroom, after: kitchen)
      let first = try household.task(bathroom).id
      func rename(_ id: UUID, _ title: String) throws {
        let task = try #require(try household.list(.owner).all.first { $0.id == id })
        let opened = try household.draft(of: task)
        var draft = opened
        draft.title = title
        try household.save(draft, over: opened, to: id)
      }
      func remake() throws -> String {
        try household.pick(nil, for: household.task(kitchen))
        #expect(try household.list(.owner).templates.isEmpty)
        let id = try household.record("First").templateID
        try household.pick(id, for: household.task(kitchen))
        return try household.list(.owner).templates.map(\.title).first { $0 != kitchen } ?? ""
      }
      try rename(first, "First")
      try household.check(kitchen)
      let second = try #require(try household.list(.owner).upcoming.first).id
      try rename(second, "Second")
      time.advance(by: 3 * dayLength)
      try household.add(kitchen)

      // Two to do.
      #expect(try remake() == "Second")
      // An older one to do and a newer that is finished.
      try household.setCompleted(second, true)
      #expect(try remake() == "First")
      // Only finished ones.
      try household.setCompleted(first, true)
      #expect(try remake() == "Second")
      // Its history goes on.
      #expect(try household.template("Second").timesDone.count == 2)
    }
  }

  // One made anew has what the task is now, and nothing that the old one held.
  @Test func replacesAllThatOneThatEndedHeld() throws {
    try withHousehold { household, _ in
      try household.add(bathroom, note: "Tiles", due: day("2026-12-25"))
      try household.edit(bathroom) { $0.checklist = [.init(text: "Sink"), .init(text: "Tub")] }
      try household.add(kitchen)
      let id = try household.record(bathroom).templateID
      try household.pick(id, for: household.task(kitchen))
      try household.pick(nil, for: household.task(kitchen))
      try household.edit(bathroom) {
        $0.note = ""
        $0.due = nil
        $0.checklist.removeFirst()
      }
      try household.pick(id, for: household.task(kitchen))
      var template = try household.template(bathroom)
      #expect(template.note.isEmpty && template.due == nil && template.start == .day(.that))
      #expect(template.checklist.map(\.text) == ["Tub"])

      // Nothing brings back an item under the ID it had, so a task with it gets it under another.
      try household.pick(nil, for: household.task(kitchen))
      let sink = UUID()
      try household.edit(bathroom) { $0.checklist = [.init(id: sink, text: "Sink")] }
      for kept in [true, false, true] {
        let opened = try household.draft(of: household.task(bathroom))
        try household.pick(id, for: household.task(kitchen))
        #expect(try household.template(bathroom).checklist.map(\.text) == ["Sink"])
        if !kept { continue }
        template = try household.template(bathroom)
        var draft = try household.draft(of: template)
        draft.checklist = []
        try household.save(draft, over: household.draft(of: template), to: template.id)
        #expect(try household.template(bathroom).checklist.isEmpty)
        try household.pick(nil, for: household.task(kitchen))
        #expect(try household.draft(of: household.task(bathroom)) == opened)
      }
    }
  }

  @Test func aTemplateInUseIsPickedAsItIs() throws {
    try withHousehold { household, _ in
      try household.add("Hall")
      try household.addCircle()
      try household.edit(bathroom) { $0.title = "Bath" }
      let templates = try household.records(.template)
      try household.schedule("Bath", after: "Hall", days: 1)
      #expect(try household.records(.template) == templates)
      #expect(
        try household.waiting().prefix(2) == [
          "\(bathroom): 1 day after Hall", "\(bathroom): 3 days after \(kitchen)",
        ]
      )
    }
  }
}

// Skipping an entry, and deleting one.
struct EntryDeletionTests {
  // The wait counts from the day that it is skipped, or from the entry's own while that is ahead.
  @Test(
    arguments: [
      (nil, nil, "2026-12-28", "Mon, Dec 28"), ("2026-12-22", nil, "2026-12-28", "Mon, Dec 28"),
      ("2027-01-02", nil, "2027-01-05", "Tue, Jan 5"),
      (nil, "2027-01-02", "2027-01-05", "Tue, Jan 5"),
    ] as [(String?, String?, String, String)]
  )
  func skippingGoesOnToTheNext(
    start: String?,
    due: String?,
    comes: String,
    label: String
  ) throws {
    try withHousehold { household, _ in
      try household.addCircle()
      try household.delete(household.task(bathroom).id)
      try household.edit(kitchen) {
        $0.start = start.flatMap(Day.init).map(Due.day)
        $0.due = due.flatMap(Day.init).map(Due.day)
      }
      let task = try household.task(kitchen)
      let question = try #require(try household.skipQuestion(for: task))
      #expect(question.title == "Skip \u{201C}\(kitchen)\u{201D}?")
      #expect(question.message == "\(bathroom) starts \(label).")
      let before = try household.rows()
      try household.skip(question)
      #expect(try household.upcoming(.owner) == [bathroom])
      #expect(try household.task(bathroom).start == day(comes))
      // Nothing of it is in the history.
      #expect(try household.completed(.owner).isEmpty)
      #expect(try household.template(kitchen).timesDone.isEmpty)
      let skipped = try #require(try household.deleted(.owner).first)
      #expect(skipped.isSkipped && skipped.title == kitchen)

      // A second yes changes nothing.
      let records = try household.records(.task)
      #expect(throws: Household.Failure.missing) { try household.skip(question) }
      #expect(try household.records(.task) == records)

      try household.restore(skipped.id)
      #expect(try household.rows() == before)
      #expect(try household.deleted(.owner).map(\.title) == [bathroom])
      try household.skip(household.task(kitchen))
      #expect(try household.upcoming(.owner) == [bathroom])
    }
  }

  // Only what schedules another can be skipped, and the question is about that alone.
  @Test func skipsOnlyWhatSchedulesAnother() throws {
    try withHousehold { household, _ in
      try household.addCircle()
      #expect(try !household.task(bathroom).hasNext)
      #expect(try household.skipQuestion(for: household.task(bathroom)) == nil)
      #expect(try household.skipQuestion(for: household.template(kitchen)) == nil)
      let question = try #require(try household.skipQuestion(for: household.task(kitchen)))
      try household.pick(
        household.record(bathroom).templateID,
        for: household.task(kitchen),
        days: 9
      )
      let records = try household.records(.task)
      try household.skip(question)
      #expect(try household.records(.task) == records)
    }
  }

  @Test func theDeleteQuestionSaysWhatEnds() throws {
    try withHousehold { household, _ in
      try household.addCircle()
      func question(_ task: TaskItem) throws -> String { try household.deletion(of: task).message }
      let back = "Either of you can put it back for 30 days."
      #expect(
        try question(household.task(bathroom))
          == "Another one comes 3 days after \(kitchen). \(back)"
      )
      // The kitchen's own is named first, though the bathroom's is first in Upcoming.
      #expect(
        try question(household.task(kitchen))
          == "No more will come. The templates for \(kitchen) and \(bathroom) go with it. \(back)"
      )
      try household.pick(household.record(kitchen).templateID, for: household.task(bathroom))
      #expect(
        try question(household.task(kitchen))
          == "Another one comes 3 days after \(bathroom). \(back)"
      )

      try household.add("Oven", due: day("2026-12-25"))
      try household.add("Hall")
      try household.schedule("Oven", after: "Hall", days: 1)
      #expect(
        try question(household.task("Oven")) == "Another one is due 1 day after Hall. \(back)"
      )
      #expect(try question(household.task("Hall")) == "The template for Oven goes with it. \(back)")
      try household.add("Taxes")
      #expect(try question(household.task("Taxes")) == back)
    }
  }

  // Otherwise the one done before it would take its place.
  @Test func deletingTheCompletedOneTakesEveryTime() throws {
    try withHousehold { household, time in
      try household.addCircle()
      try household.delete(household.task(bathroom).id)
      for title in [kitchen, bathroom, kitchen, bathroom, kitchen] {
        try household.check(title)
        time.advance(by: 3 * dayLength)
      }
      #expect(try household.completed(.owner) == [kitchen, bathroom])
      let done = try #require(try household.list(.owner).completed.first)
      #expect(done.timesDone.count == 3 && done.isDoneEntry)
      #expect(
        try household.deletion(of: done).message
          == "Another one comes 3 days after \(bathroom). "
          + "The other 2 times it was done go with it. "
          + "Either of you can put them all back for 30 days."
      )
      try household.delete(done.id)
      #expect(try household.completed(.owner) == [bathroom])
      #expect(try household.template(kitchen).timesDone.isEmpty)
      let deleted = try household.deleted(.owner)
      #expect(deleted.map(\.title) == [kitchen, bathroom] && deleted[0].id == done.id)

      try household.restore(done.id)
      #expect(try household.completed(.owner) == [kitchen, bathroom])
      #expect(try household.task(kitchen).timesDone == done.timesDone)
      #expect(try household.deleted(.owner).map(\.title) == [bathroom])
    }
  }

  // Of two tasks with the same title, only the picked one comes again.
  @Test func onlyThePickedOneComesAgain() throws {
    try withHousehold { household, _ in
      try household.add(bathroom, note: "Upstairs")
      try household.add(bathroom, note: "Downstairs")
      try household.add(kitchen)
      let open = try household.list(.owner).open
      let (downstairs, upstairs) = (open[1], open[2])
      try household.pick(
        household.store.read { try #require(try household.fetchTask(upstairs.id, in: $0)).record }
          .templateID,
        for: open[0]
      )
      let now = try household.list(.owner).open
      #expect(now.map(\.showsRepeat) == [false, false, true])
      #expect(now[2].comesAgain?.wait.label == "3 days after \(kitchen)")
      #expect(now[2].comesAgain?.template == (try household.template(bathroom).id))
      #expect(try household.template(bathroom).note == "Upstairs")
      try household.check(kitchen)
      // Once nothing leads to the template, neither does, and neither does the new one.
      let last = try household.list(.owner)
      #expect(!(last.open + last.upcoming).contains(where: { $0.showsRepeat }))
      #expect(Set(last.open.map(\.id)) == [downstairs.id, upstairs.id])
    }
  }

  // It is no entry there, and what it scheduled goes.
  @Test func intoAProjectAnEntryLeavesItsChain() throws {
    try withHousehold { household, _ in
      try household.addCircle()
      try household.check(kitchen)
      var draft = TaskDraft(list: .owner)
      (draft.title, draft.isProject) = ("Spring cleaning", true)
      try household.add(draft)
      let project = try household.task("Spring cleaning").id
      let entry = try #require(try household.list(.owner).upcoming.first)
      let opened = try household.draft(of: entry)
      var moved = opened
      moved.project = project
      try household.save(moved, over: opened, to: entry.id)
      #expect(try household.waiting().isEmpty)
      let record = try #require(try household.records(.task)[entry.id])
      #expect(record.value(.template) == .null && record.value(.repeats) == .null)
    }
  }

  // The one that its template was made from, too, which is a task of its own once it is out again.
  @Test func outOfAProjectATaskIsItsOwn() throws {
    try withHousehold { household, _ in
      try household.add(bathroom)
      try household.add(kitchen)
      try household.schedule(bathroom, after: kitchen)
      var draft = TaskDraft(list: .owner)
      (draft.title, draft.isProject) = ("Spring cleaning", true)
      try household.add(draft)
      let project = try household.task("Spring cleaning").id
      let id = try household.task(bathroom).id
      for place in [project, nil] {
        let lists = try household.list(.owner)
        let opened = try household.draft(of: #require(lists.task(id)))
        var moved = opened
        moved.project = place
        try household.save(moved, over: opened, to: id)
      }
      let record = try #require(try household.records(.task)[id])
      #expect(try record.templateID != household.template(bathroom).id)
      #expect(try household.list(.owner).task(id)?.comesAgain == nil)

      // One that is no entry has nothing to leave.
      try household.edit(kitchen) { $0.project = project }
      #expect(try household.record(kitchen).fields[.template] == nil)
    }
  }

  // Someone who hadn't heard that the kitchen was put back changes what is in the project that came of it. The
  // project's own record doesn't tell, so this phone brings it back.
  @Test(arguments: ["done", "renamed", "added", "nothing"])
  func aProjectStaysForAChangeToItsTasks(change: String) throws {
    try withHousehold { household, time in
      try household.add(kitchen)
      var draft = TaskDraft(list: .owner)
      (draft.title, draft.isProject) = ("Garden", true)
      try household.add(draft)
      let garden = try household.task("Garden").id
      try household.add("Weed", in: garden)
      try household.schedule("Garden", after: kitchen)
      try household.delete(garden)
      try household.check(kitchen)
      let entry = try #require(try household.list(.owner).upcoming.first)
      let weed = try #require(entry.tasks.first).id
      try household.putBack(kitchen)
      #expect(try household.store.read(household.unsettledProjects).isEmpty)

      let clock = SyncClock(time: milliseconds(time.now) - 60_000, counter: 0, phone: UUID())
      let (id, fields): (UUID, [FieldName: FieldValue]) =
        switch change {
        case "done": (weed, [.completedAt: .integer(clock.time)])
        case "renamed": (weed, [.title: .string("Weed the beds")])
        case "added":
          (
            UUID(),
            [
              .title: .string("Prune"), .list: .id(Person.owner.id), .project: .id(entry.id),
              .position: .string("9"),
            ]
          )
        // A drag is no change.
        default: (weed, [.position: .string("9")])
        }
      try household.store.receive([
        SyncRecord(type: .task, id: id, fields: fields.mapValues { SyncField($0, clock: clock) })
      ])
      let isBack = change != "nothing"
      #expect(try household.store.read(household.unsettledProjects) == (isBack ? [entry.id] : []))
      try household.settleProjects()
      #expect(try household.store.read(household.unsettledProjects).isEmpty)
      #expect(try household.open(.owner) == [kitchen])
      #expect(try household.upcoming(.owner) == (isBack ? ["Garden"] : []))
      let tasks = try household.list(.owner).upcoming.first?.tasks ?? []
      #expect(tasks.count == (change == "added" ? 2 : isBack ? 1 : 0))
      #expect(tasks.contains(where: { $0.isCompleted }) == (change == "done"))
    }
  }
}

// What a check-off does that comes from a phone which can't do the rest.
struct OwedEntryTests {
  private func addPair(to household: Household) throws {
    try household.add(bathroom)
    try household.add(kitchen)
    try household.schedule(bathroom, after: kitchen)
    try household.delete(household.task(bathroom).id)
  }

  // An older build completes it as an ordinary task, two days before this phone hears of it.
  private func completeElsewhere(_ id: UUID, on household: Household, at date: Date) throws {
    let clock = SyncClock(time: milliseconds(date), counter: 0, phone: UUID())
    let fields = [FieldName.completedAt: SyncField(.integer(milliseconds(date)), clock: clock)]
    try household.store.receive([SyncRecord(type: .task, id: id, fields: fields)])
  }

  @Test func makesTheEntryThatAnOlderBuildDidNot() throws {
    try withHousehold { household, time in
      try addPair(to: household)
      let id = try household.task(kitchen).id
      time.advance(by: 2 * dayLength)
      #expect(try household.store.read(household.owedEntries).isEmpty)
      try completeElsewhere(id, on: household, at: noon + hour)
      #expect(try household.store.read(household.owedEntries) == [id])
      try household.makeOwedEntries()
      #expect(try household.task(bathroom).start == day("2026-12-28"))
      #expect(try household.store.read(household.owedEntries).isEmpty)
      try household.makeOwedEntries()
      #expect(try household.upcoming(.owner) == [bathroom])
    }
  }

  // Another phone skips the kitchen before it hears that this one put it back, which took away the entry that
  // both had made. The wait counts as for any skip, from the kitchen's own day while that is ahead.
  @Test(arguments: [(nil, "2026-12-28"), ("2027-01-02", "2027-01-05")] as [(String?, String)])
  func makesTheEntryOfASkipThatPuttingBackTook(start: String?, comes: String) throws {
    try withHousehold { household, time in
      try addPair(to: household)
      try household.edit(kitchen) { $0.start = start.flatMap(Day.init).map(Due.day) }
      let id = try household.task(kitchen).id
      try household.check(kitchen)
      try household.putBack(kitchen)
      #expect(try household.store.read(household.owedEntries).isEmpty)
      let clock = SyncClock(time: milliseconds(noon + hour), counter: 0, phone: UUID())
      let skip: [FieldName: FieldValue] = [
        .deleted: .bool(true), .skipped: .bool(true), .deletedBy: .id(Person.owner.id),
        .scheduled: .integer(0),
      ]
      time.advance(by: 2 * dayLength)
      try household.store.receive([
        SyncRecord(type: .task, id: id, fields: skip.mapValues { SyncField($0, clock: clock) })
      ])
      #expect(try household.store.read(household.owedEntries) == [id])
      try household.makeOwedEntries()
      #expect(try household.task(bathroom).start == day(comes))
      #expect(try household.store.read(household.owedEntries).isEmpty)
      #expect(try household.deleted(.owner).map(\.title) == [kitchen, bathroom])
    }
  }

  // One that was done before it picked anything, or that is on the other person's list, isn't this phone's.
  @Test func leavesWhatItDoesNotOwe() throws {
    try withHousehold { household, time in
      try household.add(bathroom)
      try household.add(kitchen)
      try household.check(kitchen)
      time.advance(by: hour)
      try household.schedule(bathroom, after: kitchen)
      #expect(try household.store.read(household.owedEntries).isEmpty)
      // Put back and done again, it schedules.
      try household.putBack(kitchen)
      try household.check(kitchen)
      #expect(try household.upcoming(.owner) == [bathroom])

      try household.receiveSams("Mow")
      try household.schedule(bathroom, after: "Mow")
      try completeElsewhere(household.task("Mow").id, on: household, at: noon + 2 * hour)
      #expect(try household.store.read(household.owedEntries).isEmpty)
    }
  }

  @Test func aNotificationsDoneMakesTheEntry() throws {
    try withHousehold { household, _ in
      try addPair(to: household)
      let id = try household.task(kitchen).id
      #expect(try household.perform(.done, on: id, at: noon - dayLength))
      #expect(try household.task(bathroom).start == day("2026-12-27"))
      #expect(try household.store.read(household.owedEntries).isEmpty)
    }
  }
}
