import AppSync
import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync
import Synchronization
import Testing

@testable import HoneydoKit

private let days = 24 * hour

// Permanently deleting a deleted task, on a phone that Alex uses.
struct ErasingTests {
  // It is in no history, and only its own project says that it is gone.
  @Test func aProjectsTaskLeavesNothing() throws {
    try withHousehold { household, _ in
      try household.addProject("Trip", "Book", "Pack")
      try household.addProject("Cabin", "Sweep")
      let book = try household.task("Trip").tasks[0].id
      try household.delete(book)
      try household.erase(book)
      #expect(try household.deleted(.owner).isEmpty)
      #expect(try household.titles() == ["Cabin", "Pack", "Sweep", "Trip"])
      #expect(try household.record("Trip").erasedTasks == [book])
      #expect(try household.record("Cabin").erasedTasks.isEmpty)
      #expect(try household.task("Trip").tasks.map(\.title) == ["Pack"])
      #expect(try household.task("Trip").checklist.isEmpty)
    }
  }

  // An older build kept no IDs, so its turns go by the title, unless two of the project's tasks have that. A task that
  // was moved out since is in none of them once it goes, if they say which it was.
  @Test func aHistoryFromAnOlderBuildGoesByTheTitle() throws {
    try withHousehold { household, _ in
      try household.addProject("Chores", "Mop", "Dust", "Sweep", "Sweep")
      let chores = try household.task("Chores")
      let ids = chores.tasks.map(\.id)
      var history = ItemHistory()
      let titles = ["Mop", "Dust", "Sweep", "Sweep"]
      history.add(.done(1), titles.map { .init(text: $0, isChecked: true) })
      history.add(.done(2), [.init(text: "Mop", isChecked: true)])
      history.add(.done(3), [.init(text: "Wipe", isChecked: true, task: ids[1])])
      try household.store.edit { $0.write(.task, chores.id, [.itemHistory: history.value]) }
      func turns() throws -> [[String]] {
        try #require(try household.record("Chores").itemHistory).turns.map { $0.items.map(\.text) }
      }
      try household.edit("Dust") { $0.project = nil }
      for (id, left) in [
        (ids[0], [["Dust", "Sweep", "Sweep"], ["Wipe"]]),
        (ids[1], [["Dust", "Sweep", "Sweep"]]),
        (ids[2], [["Dust", "Sweep", "Sweep"]]),
      ] {
        try household.delete(id)
        try household.erase(id)
        #expect(try turns() == left)
      }
    }
  }

  // A project's tasks go with it from the history of one that they were in before too.
  @Test func aProjectsTasksLeaveEveryHistory() throws {
    try withHousehold { household, _ in
      try household.addProject("Chores", "Mop", "Dust")
      try household.addProject("Trip", "Book")
      let (chores, trip) = (try household.task("Chores"), try household.task("Trip").id)
      var history = ItemHistory()
      history.add(
        .done(1),
        chores.tasks.map { .init(text: $0.title, isChecked: true, task: $0.id) }
      )
      try household.store.edit { $0.write(.task, chores.id, [.itemHistory: history.value]) }
      try household.edit("Mop") { $0.project = trip }
      try household.delete(trip)
      try household.erase(trip)
      let left = try #require(try household.record("Chores").itemHistory)
      #expect(left.turns.map { $0.items.map(\.text) } == [["Dust"]])
      #expect(try household.titles() == ["Chores", "Dust"])
    }
  }

  // The other person had moved it into a project that this phone hears of only later. It keeps the task's ID for that
  // until it permanently deletes another 180 days on.
  @Test(arguments: [(179, ["Dust"]), (180, ["Dust", "Mop"])] as [(Double, [String])])
  func aHistoryHeardOfLaterLeavesItOut(after wait: Double, left: [String]) throws {
    try withHousehold { household, time in
      for title in ["Mop", "Trash"] { try household.add(title) }
      let mop = try household.record("Mop").id
      try household.delete(mop)
      try household.erase(mop)
      time.advance(by: wait * days)
      let trash = try household.record("Trash").id
      try household.delete(trash)
      try household.erase(trash)
      var history = ItemHistory()
      history.add(
        .done(1),
        [
          .init(text: "Dust", isChecked: true, task: UUID()),
          .init(text: "Mop", isChecked: true, task: mop),
        ]
      )
      let clock = SyncClock(time: 1, counter: 0, phone: UUID())
      let values: [FieldName: FieldValue] = [
        .title: .string("Weekly"), .list: .id(Person.second.id), .isProject: .bool(true),
        .itemHistory: history.value,
      ]
      try household.store.receive([
        SyncRecord(
          type: .task,
          id: UUID(),
          fields: values.mapValues { SyncField($0, clock: clock) }
        )
      ])
      try household.settleHistories()
      let kept = try #require(try household.record("Weekly").itemHistory)
      #expect(kept.turns.map { $0.items.map(\.text) } == [left])
    }
  }

  // Someone put it back, or it went for good, while the question showed.
  @Test func whatIsNotDeletedStays() throws {
    try withHousehold { household, time in
      try household.add("Dishes")
      try household.add("Trash")
      let (dishes, trash) = (try household.record("Dishes"), try household.record("Trash").id)
      try household.erase(dishes.id)
      #expect(try household.record("Dishes") == dishes)
      try household.delete(trash)
      time.advance(by: 30 * days)
      try household.erase(trash)
      #expect(try household.titles() == ["Dishes", "Trash"])
      try household.erase(UUID())
    }
  }

  // Each time that a task was done goes with it, which can be hundreds, so more of them read all the tasks no more
  // often.
  @Test func moreTimesTakeNoMorePassesOverTheTasks() throws {
    func passes(done times: Int) throws -> Int {
      try withHousehold { household, time in
        try household.add("Trash")
        try household.schedule("Trash", after: "Trash")
        let template = try household.template("Trash")
        try household.pick(template.id, for: template)
        for _ in 1...times {
          try household.setCompleted(#require(household.list(.owner).open.first).id, true)
          time.advance(by: 4 * days)
        }
        try household.delete(#require(household.list(.owner).completed.first).id)
        let gone = try #require(household.deleted(.owner).first)
        #expect(gone.timesAlong == times - 1)
        let count = Mutex(0)
        try household.store.writer.write { db in
          db.trace { event in
            if "\(event)".hasSuffix(#"SELECT * FROM "task""#) { count.withLock { $0 += 1 } }
          }
        }
        try household.erase(gone.id)
        try household.store.writer.write { $0.trace(options: []) }
        #expect(try household.deleted(.owner).isEmpty)
        return count.withLock(\.self)
      }
    }
    let once = try passes(done: 1)
    #expect(once > 0)
    #expect(try passes(done: 6) == once)
  }

  enum Left: CaseIterable { case own, theirs, assigned, wentAlong, putBackable, skipped }

  // A task whose project is gone for good is on a list by itself, which this phone says of Alex's own. The other
  // person's phone does of theirs, since theirs alone knows whether the project is only hidden. While someone can
  // put the project back, the task stays in it, even if a phone that hadn't heard that it was skipped has brought it
  // back.
  @Test(arguments: Left.allCases)
  func takesATaskOutOfAProjectThatIsGone(left: Left) throws {
    try withHousehold { household, time in
      let (project, task) = (UUID(), UUID())
      var values: [FieldName: FieldValue] = [
        .title: .string("Tent"), .list: .id(Person.owner.id), .project: .id(project),
      ]
      if left == .theirs || left == .assigned { values[.list] = .id(Person.second.id) }
      if left == .assigned { values[.assignedBy] = .id(Person.owner.id) }
      try household.store.edit { $0.write(.task, task, values) }
      if [.wentAlong, .putBackable, .skipped].contains(left) {
        try household.store.edit { edit in
          edit.write(
            .task,
            project,
            [
              .title: .string("Trip"), .list: .id(Person.owner.id), .isProject: .bool(true),
              .deleted: .bool(true), .skipped: .bool(left == .skipped),
              .deletedTasks: .idSet(left == .wentAlong ? [task] : []),
            ]
          )
        }
      }
      if left == .skipped {
        try household.store.edit { $0.write(.task, project, [.deleted: .bool(false)]) }
      }
      func isOut() throws -> Bool {
        try household.settleLeftovers()
        let record = try household.store.read { try RecordColumns.fetch(.task, id: task, in: $0) }
        return try #require(record).projectID == nil
      }
      #expect(try isOut() == (left == .own))
      time.advance(by: 30 * days)
      #expect(try isOut() == [.own, .putBackable, .skipped].contains(left))
    }
  }

  // It loses to a move into another project that this phone has yet to hear of.
  @Test func takingATaskOutLosesToAMove() throws {
    try withHousehold { household, _ in
      let (task, cabin) = (UUID(), UUID())
      func record(_ project: UUID, at time: Int) -> SyncRecord {
        let clock = SyncClock(time: time, counter: 0, phone: UUID())
        let values: [FieldName: FieldValue] = [
          .title: .string("Tent"), .list: .id(Person.owner.id), .project: .id(project),
        ]
        return SyncRecord(
          type: .task,
          id: task,
          fields: values.mapValues { SyncField($0, clock: clock) }
        )
      }
      try household.store.receive([record(UUID(), at: 1)])
      try household.settleLeftovers()
      #expect(try household.record("Tent").projectID == nil)
      try household.store.receive([record(cabin, at: 2)])
      #expect(try household.record("Tent").projectID == cabin)
    }
  }
}

// What the list says and does of that.
@MainActor
@Suite(.timeLimit(.minutes(5)))
struct ErasingListTests {
  @Test func theQuestionSaysThatNobodyCanPutItBack() throws {
    try withHousehold { household, time in
      try household.add("Dishes")
      try household.add("Gift", isPrivate: true)
      try household.addProject("Trip", "Book")
      try household.addProject("Cabin", "Sweep", "Air")
      try household.add("Trash")
      try household.schedule("Trash", after: "Trash")
      for _ in 1...2 {
        try household.setCompleted(household.task("Trash").id, true)
        time.advance(by: 4 * days)
      }
      let model = ListModel(
        household: household,
        viewer: Viewer(person: .owner, names: testNames)
      )
      model.start()
      let done = try #require(model.list?.completed.first)
      model.delete(done)
      for title in ["Dishes", "Gift", "Trip", "Cabin"] { try model.delete(household.task(title)) }
      for (title, message) in [
        ("Dishes", "Neither of you can put it back."), ("Gift", "You can't put it back."),
        ("Trip", "Its task goes with it. Neither of you can put it back."),
        ("Cabin", "Its 2 tasks go with it. Neither of you can put it back."),
        ("Trash", "The other time it was done goes with it. Neither of you can put it back."),
      ] {
        let task = try #require(model.list?.deleted.first { $0.title == title })
        #expect(
          model.erasure(of: task)
            == DeletionQuestion(
              title: "Permanently delete \u{201C}\(title)\u{201D}?",
              message: message,
              button: "Delete"
            )
        )
        model.erase(task)
        #expect(model.failure == nil)
        #expect(model.list?.deleted.contains { $0.title == title } == false)
      }
      #expect(model.list?.deleted.isEmpty == true)
    }
  }

  // Only once the phone has heard all that the server has does it know that a project is gone, rather than still to
  // come.
  @Test func aLeftoverComesOutOnceASyncEnds() async throws {
    let server = FakeHouseholdServer(sync: .offline)
    try await withApp(of: .owner, server) { app in
      let household = app.household
      try household.store.edit { edit in
        edit.write(
          .task,
          UUID(),
          [.title: .string("Tent"), .list: .id(Person.owner.id), .project: .id(UUID())]
        )
      }
      app.model.setActive(true)
      await until { app.model.sync.status == .offline }
      #expect(try household.record("Tent").projectID != nil)
      server.set(sync: .accepting)
      _ = await app.syncSleeper.sleeping()
      app.syncSleeper.wake()
      let observation = ValueObservation.tracking { db in
        try String.fetchOne(db, sql: "SELECT id FROM task WHERE title = 'Tent' AND project IS NULL")
      }
      for try await id in observation.values(in: household.store.writer) where id != nil { return }
    }
  }
}

extension Household {
  fileprivate func addProject(_ title: String, _ tasks: String...) throws {
    var draft = TaskDraft(list: .owner)
    (draft.title, draft.isProject) = (title, true)
    try add(draft)
    let id = try task(title).id
    for task in tasks {
      var draft = TaskDraft(list: .owner)
      (draft.title, draft.project) = (task, id)
      try add(draft)
    }
  }

  // The titles of all that the phone holds, deleted or not.
  fileprivate func titles() throws -> [String] {
    try store.read { db in try RecordColumns.fetchAll(.task, in: db) }
      .map { $0.string(.title) }.sorted()
  }
}
