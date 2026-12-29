import AppSync
import AppSyncPhone
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

private let days = 24 * hour

// Tasks that someone deleted and can put back, on a phone that Alex uses.
struct DeletedTaskTests {
  // It comes back to its place in the group it was in, with what else it held.
  @Test(arguments: Person.allCases)
  func aTaskPutBackReturnsWhereItWas(list: Person) throws {
    try withHousehold { household, time in
      try household.add("Trip", to: list, start: try day("2026-12-27"))
      for title in ["One", "Two", "Three", "Done"] {
        try household.add(title, to: list, note: "Not yet", due: Due(at: noon + hour))
      }
      try household.setCompleted(household.task("Done").id, true)
      let before = try household.list(list)
      let ids = before.all.map(\.id)
      time.advance(by: 60)
      for id in ids { try household.delete(id) }
      let deleted = try household.list(list)
      #expect(deleted.all.isEmpty)
      #expect(deleted.deleted.map(\.id) == ids.reversed())

      time.advance(by: 60)
      for id in ids {
        try household.restore(id)
        let record = try #require(
          try household.store.read { db in try RecordColumns.fetch(.task, id: id, in: db) }
        )
        #expect(record.latestFields == [.deleted])
      }
      #expect(try household.list(list) == before)
    }
  }

  // One that started meanwhile is on the list, above what was there when it did.
  @Test func aTaskThatStartedWhileItWasDeletedComesOntoTheList() throws {
    try withHousehold { household, time in
      try household.add("Shelves", start: Due(at: noon + 2 * hour))
      let shelves = try household.task("Shelves").id
      try household.delete(shelves)
      time.advance(by: hour)
      try household.add("Dishes")
      time.advance(by: 2 * hour)
      try household.add("Trash")
      try household.restore(shelves)
      #expect(try household.open(.owner) == ["Trash", "Shelves", "Dishes"])
    }
  }

  // With the times it was done, and the turns missed meanwhile to do.
  @Test(
    arguments: [
      (.schedule(.week([6]), missed: .every), 2), (.done(.week), 1),
    ] as [(RepeatRule.Basis, Int)]
  )
  func aRepeatingTaskComesBackWithItsHistory(basis: RepeatRule.Basis, toDo: Int) throws {
    try withHousehold { household, time in
      var draft = TaskDraft(list: .owner)
      draft.title = "Trash"
      draft.due = try day("2026-12-25")
      draft.repeats = RepeatRule(every: 1, basis, zone: "America/Los_Angeles")
      try household.add(draft)
      let trash = try household.task("Trash").id
      try household.setCompleted(trash, true)
      let question = household.deletion(of: try household.task("Trash"))
      #expect(
        question.message == "No more will come. Either of you can put it back for 30 days."
      )
      #expect(question.button == "Delete Task")
      try household.delete(trash)
      #expect(try household.open(.owner).isEmpty)
      #expect(try household.completed(.owner).isEmpty)
      #expect(try household.deleted(.owner).map(\.title) == ["Trash"])

      time.advance(by: 14 * days)
      try household.restore(trash)
      let task = try household.task("Trash")
      #expect(task.timesDone == [milliseconds(noon)] && task.countToDo == toDo)
      #expect(try household.completed(.owner) == ["Trash"])
      #expect(try household.open(.owner) == ["Trash"])
    }
  }

  // Nobody can put it back once its 30 days are over. Each of them is a whole one from when it was
  // deleted, and it is the last one that is under way at the end.
  @Test func aDeletedTaskGoesForGoodAfter30Days() throws {
    try withHousehold { household, time in
      try household.add("Dishes")
      try household.add("Trash")
      let (dishes, trash) = (try household.task("Dishes").id, try household.task("Trash").id)
      try household.delete(dishes)
      time.advance(by: days)
      try household.delete(trash)
      func left() throws -> [Int] {
        try household.deleted(.owner).map { $0.daysLeft(at: household.now) }
      }
      #expect(try left() == [30, 29])
      time.advance(by: 1)
      #expect(try left() == [30, 29])
      time.advance(by: 28 * days)
      #expect(try left() == [2, 1])
      time.advance(by: days - 2)
      #expect(try left() == [2, 1])
      time.advance(by: 1)
      #expect(try household.deleted(.owner).map(\.title) == ["Trash"])
      #expect(throws: Household.Failure.missing) { try household.restore(dishes) }
      try household.restore(trash)
      #expect(try household.open(.owner) == ["Trash"])
    }
  }

  // As when the other person's phone was the first to put it back.
  @Test func puttingBackATaskThatIsBackChangesNothing() throws {
    try withHousehold { household, _ in
      try household.add("Dishes")
      let dishes = try household.record("Dishes")
      try household.restore(dishes.id)
      #expect(try household.record("Dishes") == dishes)
    }
  }

  // A phone whose clock is ahead deleted it.
  @Test func aTaskDeletedAheadOfThisPhonesClockHas30DaysLeft() throws {
    try withHousehold { household, time in
      try household.add("Dishes")
      time.advance(by: hour)
      try household.delete(household.task("Dishes").id)
      time.advance(by: -hour)
      #expect(try household.deleted(.owner).first?.daysLeft(at: household.now) == 30)
    }
  }

  @Test func aDeletedTaskKeepsItsPhoto() async throws {
    let photo = try await PhotoPreparation.photo(from: SamplePicture.ofTask)
    try withHousehold { household, _ in
      try household.add("Shelf")
      try household.edit("Shelf") { $0.photo = .set(photo) }
      let shelf = try household.task("Shelf").id
      try household.delete(shelf)
      try household.restore(shelf)
      #expect(try household.task("Shelf").photo == .held(photo.address))
    }
  }

  // One whose title is still to come, or whose list, has nothing to show.
  @Test func aDeletedTaskThePhoneHasOnlyPartOfIsNotShown() throws {
    try withHousehold { household, _ in
      try household.receive("Dishes", [.deleted: .bool(true)])
      #expect(try Person.allCases.allSatisfy { try household.deleted($0).isEmpty })
    }
  }
}

// What the lists say of deleted tasks, on a phone that Alex uses.
@MainActor
@Suite(.timeLimit(.minutes(5)))
struct DeletedListTests {
  // Nothing says who deleted a task that the person whose list it is on did, or an older build.
  @Test func namesWhoeverElseDeletedATask() throws {
    try withHousehold { household, _ in
      let bySam: [FieldName: FieldValue] = [
        .deleted: .bool(true), .deletedBy: .id(Person.second.id),
      ]
      try household.receiveAssigned("Cake", bySam)
      try household.receiveAssigned("Ice", [.deleted: .bool(true)])
      try household.receiveSams("Dentist", bySam)
      try household.receiveSams("Rake")
      try household.add("Dishes")
      let (model, _) = opened(household)
      for title in ["Dishes", "Rake"] { try model.delete(household.task(title)) }
      for (title, deleter) in [
        ("Cake", "Sam"), ("Ice", nil), ("Dentist", nil), ("Rake", "you"), ("Dishes", nil),
      ] {
        let deleted = try Person.allCases.flatMap(household.deleted)
        let task = try #require(deleted.first { $0.title == title })
        #expect(model.deleter(of: task) == deleter, "\(title)")
        #expect(model.daysLeft(task) == "30 days left")
      }
    }
  }

  @Test func theQuestionSaysWhoCanPutItBack() throws {
    try withHousehold { household, _ in
      try household.receiveSams("Dentist")
      try household.add("Gift", isPrivate: true)
      let (model, _) = opened(household)
      for (title, who) in [("Dentist", "Either of you"), ("Gift", "You")] {
        let question = DeletionQuestion(
          title: "Delete \u{201C}\(title)\u{201D}?",
          message: "\(who) can put it back for 30 days.",
          button: "Delete Task"
        )
        let task = try household.task(title)
        #expect(model.deletion(of: task) == question)
        model.open(task)
        #expect(model.form?.deletion == question)
        model.form = nil
      }
      model.add()
      #expect(model.form?.deletion == nil)
    }
  }

  @Test func putsATaskBackOnTheListThatShows() throws {
    try withHousehold { household, _ in
      try household.receiveSams("Dentist")
      let (model, _) = opened(household)
      model.person = .second
      try model.delete(household.task("Dentist"))
      #expect(model.list?.open.isEmpty == true)
      let deleted = try #require(model.list?.deleted.first)
      // Its notification opens nothing while it is gone, or once the person puts it back.
      model.open(deleted.id)
      model.restore(deleted)
      #expect(model.failure == nil && model.form == nil)
      #expect(model.list?.open.map(\.title) == ["Dentist"])
      #expect(model.list?.deleted.isEmpty == true)
    }
  }

  // Each goes as its own days end, on either list, with nothing written.
  @Test func aTasksDaysEndWhileTheAppIsOpen() async throws {
    let time = FakeTime()
    let household = try syncingHousehold(of: .owner, at: time)
    try household.add("Dishes")
    try household.receiveSams("Dentist")
    try household.delete(household.task("Dishes").id)
    time.advance(by: hour)
    try household.delete(household.task("Dentist").id)
    time.advance(by: 29 * days)
    let (model, sleeper) = opened(household)
    let dishes = try #require(model.list?.deleted.first)
    #expect(model.daysLeft(dishes) == "1 day left")

    await sleeper.sleeps(for: .seconds(23 * hour))
    time.advance(by: 23 * hour)
    sleeper.wake()
    await until { model.list?.deleted.isEmpty == true }
    model.person = .second
    #expect(model.list?.deleted.map(\.title) == ["Dentist"])
    await sleeper.sleeps(for: .seconds(hour))
    time.advance(by: hour)
    sleeper.wake()
    await until { model.list?.deleted.isEmpty == true }
    // The one put back too late, as from a row that was still on screen.
    model.restore(dishes)
    #expect(model.failure == "That task is no longer there.")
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
