import AppSync
import AppSyncHarness
import AppSyncPhone
import AppSyncServer
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

extension TestPhone {
  fileprivate func someday(_ person: Person) throws -> [String] {
    try list(of: person).someday.map(\.title)
  }

  // Puts a task into Someday, or takes it out, as a swipe does.
  fileprivate func swipe(_ title: String, _ isSomeday: Bool = true) throws {
    try household.setSomeday(task(title).id, isSomeday)
  }

  fileprivate func addProject(_ title: String, to list: Person) throws {
    try add(title, to: list) { $0.isProject = true }
  }
}

private let weekly = RepeatRule(every: 1, .done(.week), zone: "America/Los_Angeles")

// Tasks in Someday on both people's phones, as edits that they made apart merge.
@Suite(.timeLimit(.minutes(5)))
struct SomedayTests {
  // What Ben does with the shelves, which are on his list, while Ann puts them into Someday there.
  struct Race: Sendable, CustomTestStringConvertible {
    let testDescription: String
    // Whether the shelves have a date, and so Ann puts them there with the form.
    var isDated = false
    let act: @Sendable (TestPhone) throws -> Void
    var someday: [String] = []
    var open: [String] = []
    var upcoming: [String] = []
    var completed: [String] = []
    var deleted: [String] = []
    // On Ann's list.
    var annsSomeday: [String] = []
    // What the shelves' fields come to.
    var shelves: [FieldName: FieldValue] = [:]
  }

  private static let races: [Race] = [
    Race(
      testDescription: "Given a due date",
      act: { ben in try ben.edit("Shelves") { $0.due = Due(at: minute(60)) } },
      open: ["Shelves"],
      shelves: [.due: .integer(milliseconds(minute(60)))]
    ),
    Race(
      testDescription: "Given another due date",
      isDated: true,
      act: { ben in try ben.edit("Shelves") { $0.due = Due(at: minute(90)) } },
      open: ["Shelves"],
      shelves: [.due: .integer(milliseconds(minute(90)))]
    ),
    Race(
      testDescription: "Given a start to come",
      act: { ben in try ben.edit("Shelves") { $0.start = Due(at: minute(60)) } },
      upcoming: ["Shelves"]
    ),
    Race(
      testDescription: "Given a repeat",
      act: { ben in
        try ben.edit("Shelves") { ($0.due, $0.repeats) = (Due(at: minute(60)), weekly) }
      },
      open: ["Shelves"],
      shelves: [.repeats: weekly.value]
    ),
    Race(
      testDescription: "Given a time to notify",
      act: { ben in try ben.edit("Shelves") { $0.notifyAt = milliseconds(minute(60)) } },
      open: ["Shelves"],
      shelves: [.notifyAt: .integer(milliseconds(minute(60)))]
    ),
    Race(
      testDescription: "Told to remind until it is done",
      act: { ben in
        try ben.edit("Shelves") {
          ($0.notifyAt, $0.remindEvery) = (milliseconds(minute(60)), every(2, .hour))
        }
      },
      open: ["Shelves"],
      shelves: [.remindEvery: every(2, .hour).value]
    ),
    // An interval has nothing to go on from there.
    Race(
      testDescription: "Told to go on reminding",
      isDated: true,
      act: { ben in try ben.edit("Shelves") { $0.remindEvery = every(2, .hour) } },
      someday: ["Shelves"],
      shelves: [.due: .null]
    ),
    Race(
      testDescription: "Snoozed",
      isDated: true,
      act: { ben in try ben.household.perform(.inAnHour, on: ben.task("Shelves").id) },
      open: ["Shelves"],
      shelves: [.due: .null]
    ),
    Race(
      testDescription: "Renamed",
      isDated: true,
      act: { ben in try ben.edit("Shelves") { $0.title = "Bookcase" } },
      someday: ["Bookcase"],
      shelves: [.due: .null]
    ),
    Race(
      testDescription: "Completed",
      isDated: true,
      act: { ben in try ben.complete("Shelves") },
      completed: ["Shelves"]
    ),
    Race(
      testDescription: "Completed and put back",
      act: { ben in
        try ben.complete("Shelves")
        try ben.household.setCompleted(ben.task("Shelves").id, false)
      },
      someday: ["Shelves"]
    ),
    Race(
      testDescription: "Deleted",
      act: { ben in try ben.delete("Shelves") },
      deleted: ["Shelves"]
    ),
    Race(
      testDescription: "Assigned",
      isDated: true,
      act: { ben in
        try ben.edit("Shelves") { ($0.list, $0.notifyWhenDone) = (.owner, true) }
      },
      annsSomeday: ["Shelves"],
      shelves: [.assignedBy: .id(Person.second.id), .notifyWhenDone: .bool(true)]
    ),
    Race(
      testDescription: "Moved into a project",
      act: { ben in
        let garden = try ben.task("Garden").id
        try ben.edit("Shelves") { $0.project = garden }
      }
    ),
  ]

  // Ann does so before Ben or after him, and either's phone syncs first.
  @Test(arguments: races, [false, true])
  func whileTheOtherPersonPutsItThere(race: Race, isAnnFirst: Bool) async throws {
    for annSyncsFirst in [false, true] {
      try await withPhones { server, ann, ben, other in
        ben.time.set(-20)
        try ben.addProject("Garden", to: .second)
        try ben.add("Shelves", to: .second, due: race.isDated ? Due(at: minute(30)) : nil)
        #expect(try await server.settle(ann, ben, other) == [])

        ann.time.set(isAnnFirst ? 10 : 30)
        if race.isDated {
          try ann.edit("Shelves") { $0.isSomeday = true }
        } else {
          try ann.swipe("Shelves")
        }
        ben.time.set(20)
        try race.act(ben)
        try await converge(annSyncsFirst ? [ann, ben, other] : [other, ben, ann], on: server)

        for phone in [ann, ben, other] {
          phone.time.set(40)
          #expect(try phone.someday(.second) == race.someday)
          #expect(try phone.open(.second).filter { $0 != "Garden" } == race.open)
          #expect(try phone.upcoming(.second) == race.upcoming)
          #expect(try phone.completed(.second) == race.completed)
          #expect(try phone.deleted(.second) == race.deleted)
          #expect(try phone.someday(.owner) == race.annsSomeday)
          #expect(try phone.open(.owner).isEmpty)
          let shown = race.someday + race.open + race.upcoming + race.completed + race.deleted
          let isInGarden = shown.isEmpty && race.annsSomeday.isEmpty
          #expect(
            try phone.task("Garden").tasks.map(\.title) == (isInGarden ? ["Shelves"] : [])
          )
        }
        let shelves = try #require(
          try ann.records().first { ["Shelves", "Bookcase"].contains($0.string(.title)) }
        )
        for (field, value) in race.shelves { #expect(shelves.value(field) == value, "\(field)") }
      }
    }
  }

  // The dishes repeat. Checking them off gives them their next date, which wins, though they no longer repeat.
  @Test(arguments: [10, 30])
  func checkedOffWhileTheOtherPersonPutsItThere(ann seconds: Int) async throws {
    try await withPhones { server, ann, ben, other in
      try ben.add("Dishes", to: .second, due: Due(at: minute(30))) { $0.repeats = weekly }
      #expect(try await server.settle(ann, ben, other) == [])
      ann.time.set(seconds)
      try ann.edit("Dishes") { $0.isSomeday = true }
      ben.time.set(20)
      try ben.complete("Dishes")
      try await converge([ann, ben, other], on: server)
      for phone in [ann, ben, other] {
        let dishes = try phone.task("Dishes")
        #expect(dishes.due != nil && dishes.repeats == nil && dishes.timesDone.count == 1)
        #expect(try phone.open(.second) == ["Dishes"])
        #expect(try phone.someday(.second).isEmpty)
      }
    }
  }

  enum Entrance: CaseIterable { case form, formOnceHeard, swipe }

  // Each of Ben's phones makes the bathroom's next entry as he checks the kitchen off there, the later one once its
  // template has a due date too, which the first hasn't heard of. The dates that it gives the entry are nobody's,
  // so he can still put it into Someday, whether or not his phone has them yet.
  @Test(arguments: Entrance.allCases)
  func anEntryThatTwoPhonesMadeStaysThere(entrance: Entrance) async throws {
    try await withPhones { server, ann, ben, other in
      for title in ["Bathroom", "Kitchen"] { try ben.add(title, to: .second) }
      let bathroom = try ben.task("Bathroom").id
      let template = try #require(try ben.records().first { $0.id == bathroom }).templateID
      try ben.edit("Kitchen") { ($0.repeats, $0.picked) = (weekly, template) }
      try ben.delete("Bathroom")
      #expect(try await server.settle(ben, ann, other) == [])
      ben.time.set(10)
      try ben.complete("Kitchen")
      other.time.set(20)
      let undated = TaskDraft(try other.template("Bathroom"), for: .second)
      var dated = undated
      dated.due = .day(.that)
      try other.household.save(dated, over: undated, to: template)
      try other.complete("Kitchen")

      ben.time.set(30)
      let entry = try #require(try ben.list(of: .second).upcoming.first)
      let opened = TaskDraft(entry, for: .second)
      var draft = opened
      draft.isSomeday = true
      switch entrance {
      case .form: try ben.household.save(draft, over: opened, to: entry.id)
      case .formOnceHeard:
        try await converge([other, ben, ann], on: server)
        try ben.household.save(draft, over: opened, to: entry.id)
      case .swipe:
        try ben.edit("Bathroom") { $0.start = nil }
        try ben.swipe("Bathroom")
      }
      try await converge([ben, other, ann], on: server)
      for phone in [ann, ben, other] {
        #expect(try phone.someday(.second) == ["Bathroom"])
        #expect(try phone.upcoming(.second).isEmpty && phone.open(.second).isEmpty)
      }
    }
  }

  // Once both phones have it there, whoever takes its date away again leaves it on the list.
  @Test func aDateThatWonKeepsItOutOnceItGoes() async throws {
    try await withPhones { server, ann, ben, other in
      try ben.add("Shelves", to: .second)
      try ben.add("Trip", to: .second)
      #expect(try await server.settle(ann, ben, other) == [])
      ann.time.set(20)
      for title in ["Shelves", "Trip"] { try ann.swipe(title) }
      ben.time.set(10)
      try ben.edit("Shelves") { $0.due = Due(at: minute(60)) }
      try ben.edit("Trip") { $0.notifyAt = milliseconds(minute(60)) }
      #expect(try await server.settle(ann, ben, other) == [])
      ann.time.set(30)
      try ann.edit("Shelves") { $0.due = nil }
      // To Ann's list, whose reminders start anew.
      try ann.edit("Trip") { ($0.notifyAt, $0.list) = (nil, .owner) }
      #expect(try await server.settle(ann, ben, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.open(.second) == ["Shelves"])
        #expect(try phone.open(.owner) == ["Trip"])
        #expect(try phone.someday(.second).isEmpty && phone.someday(.owner).isEmpty)
      }
    }
  }

  // Ben drags what Ann takes out, and moves the rest of Someday while she adds to it.
  @Test func bothPeopleArrangeSomeday() async throws {
    try await withPhones { server, ann, ben, other in
      for title in ["Three", "Two", "One"] {
        try ben.add(title, to: .second)
        try ben.swipe(title)
      }
      try ben.add("Shelves", to: .second)
      #expect(try await server.settle(ann, ben, other) == [])
      ann.time.set(10)
      try ann.swipe("Three", false)
      try ann.swipe("Shelves")
      ben.time.set(20)
      try ben.drag("One", before: nil)
      #expect(try await server.settle(ann, ben, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.someday(.second) == ["Shelves", "Two", "One"])
        #expect(try phone.open(.second) == ["Three"])
      }
    }
  }

  // Ben's phone has the build before Someday, which shows what Ann puts there on his list and leaves it there
  // for her as he assigns it back to her. The update's migration has the phone reconcile, which brings it.
  @Test func anEarlierBuildSyncsAndGetsSomedayOnceUpdated() async throws {
    try await withPhones { server, ann, ben, _ in
      ben.link.hide([.task: [.someday]])
      for title in ["Shelves", "Trip", "Cake"] {
        try ann.add(title, to: .second)
        try ann.swipe(title)
      }
      #expect(await ann.sync() == .synced)
      #expect(await ben.sync() == .synced)
      #expect(try ben.open(.second) == ["Cake", "Trip", "Shelves"])
      #expect(try ben.someday(.second).isEmpty)
      ben.time.set(10)
      try ben.edit("Shelves") { $0.note = "Level them" }
      try ben.edit("Trip") { $0.due = Due(at: minute(60)) }
      try ben.edit("Cake") { $0.list = .owner }
      #expect(await ben.sync() == .synced)
      #expect(await ann.sync() == .synced)
      #expect(try ann.someday(.second) == ["Shelves"])
      #expect(try ann.open(.second) == ["Trip"])
      #expect(try ann.someday(.owner) == ["Cake"])

      ben.link.hide([:])
      try ben.store.edit { edit in try SyncTables.reconcile(in: edit.db) }
      #expect(try await server.settle(ben, ann) == [])
      for phone in [ann, ben] {
        #expect(try phone.someday(.second) == ["Shelves"])
        #expect(try phone.task("Shelves").note == "Level them")
        #expect(try phone.open(.second) == ["Trip"])
        #expect(try phone.someday(.owner) == ["Cake"])
      }
    }
  }

  // Ben hears of each as Ann assigns it, and she once it is done, but he hears of no date that one had.
  @Test func whatTheTwoPeopleHear() async throws {
    try await withNotifiedPhones { run in
      let (ann, ben) = (run.ann, run.ben)
      try ann.add("Shelves", to: .second, due: Due(at: minute(60))) {
        ($0.notifyNow, $0.notifyWhenDone) = (true, true)
      }
      try ann.add("Treehouse", to: .second) {
        ($0.isSomeday, $0.notifyNow, $0.notifyWhenDone) = (true, true, true)
      }
      for phone in [ann, ben] { #expect(await phone.sync() == .synced) }
      let assigned = "Ben: Ann assigned you a task"
      #expect(try await run.heard() == [assigned, assigned])

      ben.time.set(10)
      try ben.edit("Shelves") { $0.isSomeday = true }
      #expect(await ben.sync() == .synced)
      run.clock.advance(by: .seconds(2 * 3600))
      #expect(try await run.heard() == [])
      for title in ["Shelves", "Treehouse"] { try ben.complete(title) }
      #expect(await ben.sync() == .synced)
      #expect(try await run.heard() == [NotificationTests.done, NotificationTests.done])
    }
  }
}
