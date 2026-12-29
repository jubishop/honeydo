import AppSync
import AppSyncPhone
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

// What each action writes, on a phone that Alex uses.
struct TaskEditTests {
  private static let switches: Set<FieldName> = [
    .notifyWhenStarts, .notifyWhenDue, .notifyAt, .notifyNow, .notifyWhenDone, .snoozedUntil,
  ]

  @Test func addsATaskToOnesOwnList() throws {
    try withHousehold { household, _ in
      try household.add("  Dishes \n")
      #expect(try household.record("Dishes").latestFields == [.title, .list, .position])

      let due = Due(at: noon + hour)
      try household.add("Gift", note: " Blue one ", due: due, isPrivate: true)
      let gift = try household.task("Gift")
      #expect(gift.note == "Blue one")
      #expect(gift.due == due)
      #expect(gift.isPrivate)
      #expect(gift.assignedBy == nil)
      // A due time notifies from the start.
      #expect(try household.record("Gift").bool(.notifyWhenDue))

      try household.add("Taxes", due: try day("2026-12-31"))
      #expect(try household.record("Taxes").fields[.notifyWhenDue] == nil)
      #expect(try household.open(.owner) == ["Taxes", "Gift", "Dishes"])
    }
  }

  @Test func refusesATitleOrNoteOutsideItsLimits() throws {
    try withHousehold { household, _ in
      #expect(throws: Household.Failure.invalidTitle) { try household.add(" ") }
      #expect(throws: Household.Failure.invalidTitle) {
        try household.add(String(repeating: "a", count: 201))
      }
      #expect(throws: Household.Failure.invalidNote) {
        try household.add("Dishes", note: String(repeating: "a", count: 5001))
      }
      try household.add(
        String(repeating: "a", count: 200),
        note: String(repeating: "a", count: 5000)
      )
      #expect(try household.open(.owner).count == 1)
    }
  }

  @Test func assignsANewTask() throws {
    try withHousehold { household, _ in
      try household.receiveSams("Dentist")
      // The form hides the private option for the other person's list.
      try household.add("Dishes", to: .second, due: Due(at: noon + hour), isPrivate: true)
      #expect(try household.open(.owner).isEmpty)
      #expect(try household.open(.second) == ["Dishes", "Dentist"])
      let task = try household.task("Dishes")
      #expect(task.assignedBy == .owner)
      #expect(!task.isPrivate)
      let record = try household.record("Dishes")
      #expect(
        record.latestFields
          == Self.switches.union([.title, .list, .position, .due, .assignedBy, .markedPrivate])
      )
      #expect(record.bool(.notifyWhenDue))
      #expect(!record.bool(.notifyNow) && !record.bool(.notifyWhenDone))
    }
  }

  @Test func assignsATaskOfOnesOwn() throws {
    try withHousehold { household, time in
      try household.receiveSams("Dentist")
      try household.add("Gift", due: Due(at: noon + hour), isPrivate: true)
      let notifyAt = milliseconds(noon) + 5
      let id = try household.task("Gift").id
      try household.store.edit { $0.write(.task, id, [.notifyAt: .integer(notifyAt)]) }
      time.advance(by: 60)
      try household.edit("Gift") { $0.list = .second }
      #expect(try household.open(.owner).isEmpty)
      #expect(try household.open(.second) == ["Gift", "Dentist"])
      let task = try household.task("Gift")
      #expect(task.id == id)
      #expect(task.assignedBy == .owner)
      #expect(!task.isPrivate)
      let record = try household.record("Gift")
      #expect(
        record.latestFields
          == Self.switches.union([.list, .position, .assignedBy, .markedPrivate])
      )
      #expect(!record.bool(.markedPrivate))
      // It still notifies when it did.
      #expect(record.bool(.notifyWhenDue))
      #expect(record.integer(.notifyAt) == notifyAt)
    }
  }

  // It arrives marked as from whoever sent it back, with every notification off.
  @Test func assignsATaskBack() throws {
    try withHousehold { household, _ in
      let on: [FieldName: FieldValue] = [
        .start: .integer(milliseconds(noon - hour)), .notifyWhenStarts: .bool(true),
        .due: .integer(milliseconds(noon + hour)), .notifyWhenDue: .bool(true),
        .notifyAt: .integer(milliseconds(noon)), .notifyNow: .bool(true),
        .notifyWhenDone: .bool(true), .snoozedUntil: .integer(milliseconds(noon)),
      ]
      try household.receiveAssigned("Cake", on)
      try household.receiveAssigned("Ice", on)
      #expect(try household.task("Cake").assignedBy == .second)
      try household.edit("Cake") { $0.list = .second }
      #expect(try household.open(.owner) == ["Ice"])
      #expect(try household.task("Cake").assignedBy == .owner)
      let record = try household.record("Cake")
      for field in [FieldName.notifyWhenStarts, .notifyWhenDue, .notifyNow, .notifyWhenDone] {
        #expect(!record.bool(field), "\(field)")
      }
      #expect(record.integer(.notifyAt) == nil)
      #expect(record.integer(.snoozedUntil) == nil)

      // A time given in the same edit notifies.
      try household.receiveAssigned("Candles")
      try household.edit("Candles") {
        $0.list = .second
        $0.due = Due(at: noon + hour)
      }
      #expect(try household.record("Candles").bool(.notifyWhenDue))
    }
  }

  @Test func writesTheSwitchesThatTheFormShows() throws {
    try withHousehold { household, _ in
      let (due, chosen) = (Due(at: noon + hour), milliseconds(noon + 2 * hour))
      func add(_ title: String, to list: Person, _ change: (inout TaskDraft) -> Void) throws {
        var draft = TaskDraft(list: list)
        draft.title = title
        change(&draft)
        try household.add(draft)
      }
      try add("Dishes", to: .owner) {
        $0.due = due
        $0.notifyWhenDue = false
        $0.notifyAt = chosen
        // They show only while assigning.
        $0.notifyNow = true
        $0.notifyWhenDone = true
      }
      let dishes = try household.record("Dishes")
      #expect(dishes.latestFields == [.title, .list, .position, .due, .notifyAt])
      #expect(dishes.integer(.notifyAt) == chosen)

      try add("Trash", to: .second) {
        $0.due = due
        $0.notifyWhenDue = false
      }
      try add("Cake", to: .second) {
        $0.notifyAt = chosen
        $0.notifyNow = true
        $0.notifyWhenDone = true
      }
      let (trash, cake) = (try household.record("Trash"), try household.record("Cake"))
      for field in [FieldName.notifyWhenDue, .notifyNow, .notifyWhenDone] {
        #expect(!trash.bool(field), "\(field)")
        #expect(cake.bool(field) == (field != .notifyWhenDue), "\(field)")
      }
      #expect(trash.integer(.notifyAt) == nil)
      #expect(cake.integer(.notifyAt) == chosen)
    }
  }

  @Test func editingASwitchWritesItAlone() throws {
    try withHousehold { household, _ in
      try household.add("Dishes", due: Due(at: noon + hour))
      try household.edit("Dishes") { $0.notifyWhenDue = false }
      #expect(try household.record("Dishes").latestFields == [.notifyWhenDue])
      #expect(try !household.record("Dishes").bool(.notifyWhenDue))
      // A new time to notify at ends a snooze, as a new due time does.
      try household.edit("Dishes") { $0.notifyAt = milliseconds(noon + hour) }
      #expect(try household.record("Dishes").latestFields == [.notifyAt, .snoozedUntil])
      try household.edit("Dishes") { $0.notifyAt = nil }
      #expect(try household.record("Dishes").integer(.notifyAt) == nil)

      // A due time whose switch the person turned off notifies nobody, even on a task whose last
      // due time did.
      try household.edit("Dishes") { $0.notifyWhenDue = true }
      try household.edit("Dishes") { $0.due = nil }
      try household.edit("Dishes") {
        $0.due = Due(at: noon + hour)
        $0.notifyWhenDue = false
      }
      #expect(try !household.record("Dishes").bool(.notifyWhenDue))
    }
  }

  @Test func editingWritesOnlyWhatChanged() throws {
    try withHousehold { household, _ in
      try household.add("Dishes", note: "Pans too", due: try day("2026-12-26"))
      try household.edit("Dishes") { $0.title = "Dishes " }
      #expect(try household.record("Dishes").latestFields.contains(.position))
      try household.edit("Dishes") { $0.title = "All dishes" }
      #expect(try household.record("All dishes").latestFields == [.title])
      try household.edit("All dishes") { $0.note = "" }
      #expect(try household.record("All dishes").latestFields == [.note])
      #expect(try household.task("All dishes").note.isEmpty)

      // A due time turns its notification on, and a later one leaves it as it is.
      try household.edit("All dishes") { $0.due = Due(at: noon + hour) }
      #expect(
        try household.record("All dishes").latestFields == [.due, .snoozedUntil, .notifyWhenDue]
      )
      try household.edit("All dishes") { $0.due = Due(at: noon + 2 * hour) }
      #expect(try household.record("All dishes").latestFields == [.due, .snoozedUntil])
      try household.edit("All dishes") { $0.due = nil }
      #expect(try household.record("All dishes").latestFields == [.due, .snoozedUntil])
      #expect(try household.task("All dishes").due == nil)

      try household.edit("All dishes") { $0.isPrivate = true }
      #expect(try household.record("All dishes").latestFields == [.markedPrivate, .hiddenByOwner])
      #expect(try household.task("All dishes").isPrivate)
      try household.edit("All dishes") { $0.isPrivate = false }
      #expect(try !household.task("All dishes").isPrivate)
    }
  }

  // The form was open while the other person's edit arrived.
  @Test func editingKeepsWhatArrivedMeanwhile() throws {
    try withHousehold { household, _ in
      try household.receiveAssigned("Cake")
      let opened = try household.task("Cake")
      try household.edit("Cake") { $0.note = "Ask for candles" }
      let original = try household.draft(of: opened)
      var draft = original
      draft.title = "Birthday cake"
      try household.save(draft, over: original, to: opened.id)
      #expect(try household.task("Birthday cake").note == "Ask for candles")
    }
  }

  // Whether it is Sam's own or Alex assigned it.
  @Test(arguments: [nil, Person.owner])
  func doesAnythingToATaskOnTheOtherList(assigner: Person?) throws {
    try withHousehold { household, _ in
      try household.receiveSams("Rake")
      try household.receiveSams("Dentist", assigner.map { [.assignedBy: .id($0.id)] } ?? [:])
      let id = try household.task("Dentist").id
      try household.edit("Dentist") { $0.title = "Doctor" }
      try household.move(id, before: household.task("Rake").id)
      #expect(try household.open(.second) == ["Doctor", "Rake"])
      try household.setCompleted(id, true)
      #expect(try household.completed(.second) == ["Doctor"])
      #expect(try household.record("Doctor").latestFields == [.completedAt, .completedBy])
      #expect(try household.task("Doctor").completedBy == .owner)
      try household.setCompleted(id, false)
      #expect(try household.open(.second) == ["Doctor", "Rake"])
      #expect(try household.task("Doctor").assignedBy == assigner)
      try household.delete(id)
      #expect(try household.open(.second) == ["Rake"])
      #expect(throws: Household.Failure.missing) { try household.delete(id) }
    }
  }

  // It is then Alex's own, on top, and reminds Alex as the form shows, whether it was Sam's own or Alex
  // had assigned it.
  @Test(arguments: [nil, Person.owner])
  func movesATaskToOnesOwnList(assigner: Person?) throws {
    try withHousehold { household, _ in
      try household.add("Dishes")
      var values: [FieldName: FieldValue] = [
        .due: .integer(milliseconds(noon + hour)), .notifyWhenDue: .bool(true),
        .notifyAt: .integer(milliseconds(noon)), .notifyWhenDone: .bool(true),
        .snoozedUntil: .integer(milliseconds(noon)),
        // Marked as Alex assigned it, which it was never hidden for.
        .markedPrivate: .bool(assigner != nil),
      ]
      if let assigner { values[.assignedBy] = .id(assigner.id) }
      try household.receiveSams("Dentist", values)
      try household.edit("Dentist") { $0.list = .owner }
      #expect(try household.open(.second).isEmpty)
      #expect(try household.open(.owner) == ["Dentist", "Dishes"])
      let task = try household.task("Dentist")
      #expect(task.assignedBy == nil && !task.isPrivate)
      let record = try household.record("Dentist")
      #expect(
        record.latestFields
          == Self.switches.union([.list, .position, .assignedBy, .markedPrivate, .hiddenByOwner])
      )
      #expect(record.bool(.notifyWhenDue) && record.integer(.notifyAt) == milliseconds(noon))
      #expect(!record.bool(.notifyWhenDone) && record.integer(.snoozedUntil) == nil)

      // It goes to Sam's list as any of Alex's own does, with its reminders.
      try household.edit("Dentist") { $0.list = .second }
      #expect(try household.task("Dentist").assignedBy == .owner)
      #expect(try household.record("Dentist").bool(.notifyWhenDue))
    }
  }

  @Test func hidesATaskMovedToOnesOwnList() throws {
    try withHousehold { household, _ in
      try household.receiveSams("Dentist")
      try household.receiveSams("Gift")
      try household.edit("Dentist") { $0.list = .owner }
      for isPrivate in [true, false, true] {
        try household.edit("Dentist") { $0.isPrivate = isPrivate }
        #expect(try household.task("Dentist").isPrivate == isPrivate)
        #expect(
          try household.record("Dentist").latestFields
            == [.markedPrivate, .hiddenByOwner, .assignedBy]
        )
      }
      // In the same edit too.
      try household.edit("Gift") {
        $0.list = .owner
        $0.isPrivate = true
      }
      #expect(try household.task("Gift").isPrivate)
    }
  }

  // The form offered it while the list was Alex's, or the task has left that list since it opened.
  @Test func neverHidesATaskOnTheOtherList() throws {
    try withHousehold { household, _ in
      try household.receiveSams("Dentist")
      let dentist = try household.record("Dentist")
      try household.edit("Dentist") {
        $0.list = .owner
        $0.isPrivate = true
        $0.list = .second
      }
      #expect(try household.record("Dentist") == dentist)

      try household.add("Gift")
      let gift = try household.task("Gift")
      let opened = try household.draft(of: gift)
      try household.edit("Gift") { $0.list = .second }
      let assigned = try household.record("Gift")
      var draft = opened
      draft.isPrivate = true
      try household.save(draft, over: opened, to: gift.id)
      #expect(try household.record("Gift") == assigned)
    }
  }

  // Sam took it and assigned it back while the form was open.
  @Test func neverHidesATaskThatWasAssignedMeanwhile() throws {
    try withHousehold { household, time in
      try household.add("Gift")
      let gift = try household.task("Gift")
      let opened = try household.draft(of: gift)
      time.advance(by: 60)
      let assignment: [FieldName: FieldValue] = [
        .list: .id(Person.owner.id), .assignedBy: .id(Person.second.id),
        .markedPrivate: .bool(false),
      ]
      let clock = SyncClock(time: milliseconds(noon) + 60_000, counter: 0, phone: UUID())
      try household.store.receive([
        SyncRecord(
          type: .task,
          id: gift.id,
          fields: assignment.mapValues { SyncField($0, clock: clock) }
        )
      ])
      let assigned = try household.record("Gift")
      var draft = opened
      draft.isPrivate = true
      try household.save(draft, over: opened, to: gift.id)
      #expect(try household.record("Gift") == assigned)
      #expect(try household.task("Gift").assignedBy == .second)
    }
  }

  // An open form can't change it from then on.
  @Test func deletesATaskOnOnesOwnList() throws {
    try withHousehold { household, _ in
      try household.add("Dishes")
      try household.receiveAssigned("Cake")
      for title in ["Dishes", "Cake"] {
        let task = try household.task(title)
        try household.delete(task.id)
        #expect(try household.deleted(.owner).first?.title == title)
        let draft = try household.draft(of: task)
        #expect(throws: Household.Failure.missing) {
          try household.save(draft, over: draft, to: task.id)
        }
      }
      #expect(try household.open(.owner).isEmpty)
    }
  }

  @Test func aTaskPutBackReturnsToItsPlace() throws {
    try withHousehold { household, time in
      for title in ["One", "Two", "Three", "Four"] { try household.add(title) }
      for title in ["Two", "Three"] {
        time.advance(by: 60)
        try household.setCompleted(household.task(title).id, true)
      }
      #expect(try household.open(.owner) == ["Four", "One"])
      #expect(try household.completed(.owner) == ["Three", "Two"])
      let two = try household.record("Two")
      #expect(two.latestFields == [.completedAt, .completedBy])
      #expect(two.integer(.completedAt) == milliseconds(noon + 60))
      // Completing it again keeps when it was completed.
      try household.setCompleted(two.id, true)
      #expect(try household.record("Two") == two)

      try household.setCompleted(two.id, false)
      #expect(try household.open(.owner) == ["Four", "Two", "One"])
      #expect(try household.completed(.owner) == ["Three"])
    }
  }

  // A pull can bring a task's other fields before its title.
  @Test func aTaskWithoutATitleOrListIsNotShown() throws {
    try withHousehold { household, _ in
      let clock = SyncClock(time: 1, counter: 0, phone: UUID())
      for values: [FieldName: FieldValue] in [
        [.list: .id(Person.owner.id)], [.title: .string("Dishes")],
      ] {
        try household.store.receive([
          SyncRecord(
            type: .task,
            id: UUID(),
            fields: values.mapValues { SyncField($0, clock: clock) }
          )
        ])
      }
      #expect(try household.open(.owner).isEmpty)
    }
  }
}

// How dragging and sorting arrange a list, on a phone that Alex uses.
struct ArrangeTests {
  @Test(arguments: [
    ("One", "Four", ["One", "Four", "Three", "Two"]),
    ("One", "Three", ["Four", "One", "Three", "Two"]),
    ("Four", "One", ["Three", "Two", "Four", "One"]),
    ("Four", nil, ["Three", "Two", "One", "Four"]),
  ])
  func aDragMovesOnlyItsTask(title: String, next: String?, order: [String]) throws {
    try withHousehold { household, _ in
      for title in ["One", "Two", "Three", "Four"] { try household.add(title) }
      let records = try ["One", "Two", "Three", "Four"].map(household.record)
      try household.move(
        household.task(title).id,
        before: next.map { try household.task($0).id }
      )
      #expect(try household.open(.owner) == order)
      for record in records where record.string(.title) != title {
        #expect(try household.record(record.string(.title)) == record)
      }
      #expect(try household.record(title).latestFields == [.position])
    }
  }

  @Test func aDragToWhereATaskIsWritesNothing() throws {
    try withHousehold { household, _ in
      for title in ["One", "Two"] { try household.add(title) }
      let one = try household.record("One")
      try household.move(one.id, before: nil)
      #expect(try household.record("One") == one)
    }
  }

  // Two tasks can share a place, or leave no room, so the whole list gets new ones.
  @Test func aDragWithNoRoomRewritesTheOpenTasks() throws {
    try withHousehold { household, _ in
      try household.receiveAssigned("Cake")
      try household.receiveAssigned("Ice")
      try household.add("Dishes")
      let shared = try household.open(.owner)
      try household.move(household.task("Dishes").id, before: household.task(shared[2]).id)
      #expect(try household.open(.owner) == [shared[1], "Dishes", shared[2]])
      for title in shared {
        #expect(try household.record(title).latestFields == [.position])
      }
    }
  }

  @Test func sortingPutsTheSoonestDueOnTop() throws {
    try withHousehold { household, time in
      try household.add("Any time")
      try household.add("Later today", due: Due(at: noon + 3 * hour))
      try household.add("Today", due: try day("2026-12-25"))
      try household.add("Whenever")
      try household.add("Also today", due: try day("2026-12-25"))
      try household.add("Yesterday", due: try day("2026-12-24"))
      try household.add("Done", due: try day("2026-12-24"))
      try household.setCompleted(household.task("Done").id, true)
      let kept = try ["Any time", "Whenever", "Done"].map(household.record)

      time.advance(by: 60)
      try household.sortByDue(.owner)
      let sorted = [
        "Yesterday", "Later today", "Also today", "Today", "Whenever", "Any time",
      ]
      #expect(try household.open(.owner) == sorted)
      for record in kept {
        #expect(try household.record(record.string(.title)) == record)
      }

      // Sorting again writes nothing, and a later drag stays.
      let today = try household.record("Today")
      try household.sortByDue(.owner)
      #expect(try household.record("Today") == today)
      try household.move(today.id, before: household.task("Yesterday").id)
      #expect(try household.open(.owner).first == "Today")
      // A changed date moves nothing.
      let later = try day("2027-01-30")
      try household.edit("Yesterday") { $0.due = later }
      #expect(try household.open(.owner).prefix(2) == ["Today", "Yesterday"])
      try household.sortByDue(.owner)
      #expect(
        try household.open(.owner)
          == ["Later today", "Today", "Also today", "Yesterday", "Whenever", "Any time"]
      )
    }
  }
  @Test func sortingTheOtherListLeavesOnesOwn() throws {
    try withHousehold { household, _ in
      for (title, due) in [("Later", "2026-12-31"), ("Sooner", "2026-12-26")] {
        try household.add("Own \(title)", due: day(due))
        try household.receiveSams("Sam's \(title)", [.due: .string(due)])
      }
      try household.move(household.task("Own Sooner").id, before: nil)
      try household.move(household.task("Sam's Sooner").id, before: nil)
      try household.sortByDue(.second)
      #expect(try household.open(.second) == ["Sam's Sooner", "Sam's Later"])
      #expect(try household.open(.owner) == ["Own Later", "Own Sooner"])
    }
  }
}
