import AppSync
import AppSyncHarness
import AppSyncPhone
import AppSyncServer
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

private let first = minute(60)
private let second = minute(60 + 24 * 60)
private let dayLater = 24 * 3600

private func daily(_ missed: RepeatRule.Missed) -> RepeatRule {
  RepeatRule(every: 1, .schedule(.any, missed: missed), zone: "America/Los_Angeles")
}

extension TestPhone {
  fileprivate func addProject(
    _ title: String,
    _ tasks: String...,
    to list: Person,
    repeats: RepeatRule? = nil,
    isPrivate: Bool = false
  ) throws {
    try add(title, to: list, due: repeats.map { _ in Due(at: first) }, isPrivate: isPrivate) {
      ($0.isProject, $0.repeats) = (true, repeats)
    }
    for task in tasks { try add(task, in: title) }
  }

  // Adds a task with these items to a project.
  fileprivate func add(_ title: String, in project: String, _ items: String...) throws {
    let project = try task(project)
    try add(title, to: project.list) {
      $0.project = project.id
      $0.checklist = items.map { TaskDraft.Item(text: $0) }
    }
  }

  // Moves a task as the form does, into a project, or with nil onto a list.
  fileprivate func put(_ title: String, in project: String?, on list: Person = .second) throws {
    let project = try project.map(task)
    try edit(title) { ($0.project, $0.list) = (project?.id, project?.list ?? list) }
  }

  fileprivate func check(_ text: String, of title: String) throws {
    let task = try task(title)
    let item = try #require(task.checklist.first { $0.text == text }, "No item \(text)")
    try household.setChecked(item.id, of: task.id, true)
  }

  // The titles of a person's open tasks, such as "Trip [Book *, Pack (Towels *, Hats)]" for a project with a
  // completed task and one with items.
  fileprivate func shown(_ person: Person) throws -> [String] {
    try list(of: person).open.map(Self.text)
  }

  fileprivate func shownCompleted(_ person: Person) throws -> [String] {
    try list(of: person).completed.map(Self.text)
  }

  private static func text(_ task: TaskItem) -> String {
    if task.isProject {
      return "\(task.title) [\(task.tasks.map(text).joined(separator: ", "))]"
    }
    let items = task.checklist.map { $0.isChecked ? "\($0.text) *" : $0.text }
    let title = task.project != nil && task.isCompleted ? "\(task.title) *" : task.title
    return items.isEmpty ? title : "\(title) (\(items.joined(separator: ", ")))"
  }

  // Each entry of a project's history in the same way, after the seconds from the phones' start until it was
  // done, or "missed".
  fileprivate func history(_ title: String) throws -> [String] {
    func text(_ item: ItemHistory.Item) -> String {
      let title = item.isChecked ? "\(item.text) *" : item.text
      return item.items.isEmpty
        ? title : "\(title) (\(item.items.map(text).joined(separator: ", ")))"
    }
    return try task(title).history(in: household.calendar)
      .map { entry in
        let time = "\(Int(entry.date.timeIntervalSince(PhoneTime.start)))"
        return ([entry.isFinished ? time : "missed"] + entry.items.map(text))
          .joined(separator: ", ")
      }
  }
}

// Syncs until the phones agree, has each give the tasks in its projects their copies as the app does, and
// syncs again. Then none has more to give.
private func settle(
  _ server: TestServer,
  _ phones: [TestPhone],
  sourceLocation: SourceLocation = #_sourceLocation
) async throws {
  for _ in 0..<2 {
    // What a phone settles as its sync ends goes with the next one.
    _ = try await server.settle(phones[0], phones[1], phones[2])
    #expect(
      try await server.settle(phones[0], phones[1], phones[2]) == [],
      sourceLocation: sourceLocation
    )
    for phone in phones { try phone.household.settleProjects() }
  }
  for phone in phones {
    let unsettled = try phone.store.read { try phone.household.unsettledProjects(in: $0) }
    #expect(unsettled.isEmpty, sourceLocation: sourceLocation)
  }
}

// What becomes of projects as phones change them and their tasks apart.
@Suite(.timeLimit(.minutes(5)))
struct ProjectTests {
  // Ann's list starts with her project, Garden. Ben's starts with a gift of his own on top, then the dishes,
  // which Ann assigned him, then his project, Trip.
  struct Race: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let actions: [RaceTests.Action]
    var anns = ["Garden [Dig]"]
    var bens = ["Gift", "Dishes", "Trip [Book]"]
    var bensCompleted: [String] = []
    // What can be put back, on either list.
    var deleted: [String] = []
    // What each sees of the other's list, unless that is all of it.
    var annSees: [String]?
    var benSees: [String]?
  }

  private static let races: [Race] = [
    Race(
      testDescription: "A task added before the other person moves its project",
      actions: [
        .ben(at: 10) { ben, _ in try ben.add("Tent", in: "Trip") },
        .ann(at: 20) { ann, _ in try ann.edit("Trip") { $0.list = .owner } },
      ],
      anns: ["Trip [Book, Tent]", "Garden [Dig]"],
      bens: ["Gift", "Dishes"]
    ),
    Race(
      testDescription: "A task added after the other person moves its project",
      actions: [
        .ann(at: 10) { ann, _ in try ann.edit("Trip") { $0.list = .owner } },
        .ben(at: 20) { ben, _ in try ben.add("Tent", in: "Trip") },
      ],
      anns: ["Trip [Book, Tent]", "Garden [Dig]"],
      bens: ["Gift", "Dishes"]
    ),
    Race(
      testDescription: "A project hidden before a task of one's own goes into it",
      actions: [
        .ben(at: 10) { ben, _ in try ben.edit("Trip") { $0.isPrivate = true } },
        .bensOther(at: 20) { ben, _ in try ben.put("Gift", in: "Trip") },
      ],
      bens: ["Dishes", "Trip [Book, Gift]"],
      annSees: ["Dishes"]
    ),
    Race(
      testDescription: "A project hidden after a task of one's own goes into it",
      actions: [
        .bensOther(at: 10) { ben, _ in try ben.put("Gift", in: "Trip") },
        .ben(at: 20) { ben, _ in try ben.edit("Trip") { $0.isPrivate = true } },
      ],
      bens: ["Dishes", "Trip [Book, Gift]"],
      annSees: ["Dishes"]
    ),
    Race(
      testDescription: "A project hidden while the other person adds a task",
      actions: [
        .ben(at: 10) { ben, _ in try ben.edit("Trip") { $0.isPrivate = true } },
        .ann(at: 20) { ann, _ in try ann.add("Tent", in: "Trip") },
      ],
      bens: ["Tent", "Gift", "Dishes", "Trip [Book]"],
      annSees: ["Tent", "Gift", "Dishes"]
    ),
    Race(
      testDescription: "A project hidden while the other person puts one that they assigned in it",
      actions: [
        .ann(at: 10) { ann, _ in try ann.put("Dishes", in: "Trip") },
        .ben(at: 20) { ben, _ in try ben.edit("Trip") { $0.isPrivate = true } },
      ],
      bens: ["Dishes", "Gift", "Trip [Book]"],
      annSees: ["Dishes", "Gift"]
    ),
    Race(
      testDescription: "A project moved and hidden while a task goes into it",
      actions: [
        .ann(at: 10) { ann, _ in
          try ann.edit("Trip") { ($0.list, $0.isPrivate) = (.owner, true) }
        },
        .ben(at: 20) { ben, _ in try ben.put("Gift", in: "Trip") },
      ],
      anns: ["Trip [Book]", "Garden [Dig]"],
      bens: ["Gift", "Dishes"],
      benSees: ["Garden [Dig]"]
    ),
    Race(
      testDescription: "A project completed while the other person adds a task",
      actions: [
        .ben(at: 10) { ben, _ in try ben.complete("Trip") },
        .ann(at: 20) { ann, _ in try ann.add("Tent", in: "Trip") },
      ],
      bens: ["Gift", "Dishes"],
      bensCompleted: ["Trip [Book, Tent]"]
    ),
    Race(
      testDescription: "A project deleted while the other person adds a task",
      actions: [
        .ann(at: 10) { ann, _ in try ann.add("Tent", in: "Trip") },
        .ben(at: 20) { ben, _ in try ben.delete("Trip") },
      ],
      bens: ["Tent", "Gift", "Dishes"],
      deleted: ["Trip"]
    ),
    Race(
      testDescription: "A project deleted and put back while the other person adds a task",
      actions: [
        .ann(at: 10) { ann, _ in try ann.add("Tent", in: "Trip") },
        .ben(at: 20) { ben, _ in try ben.delete("Trip") },
        .ben(at: 30) { ben, _ in try ben.restore("Trip") },
      ],
      bens: ["Gift", "Dishes", "Trip [Book, Tent]"]
    ),
    Race(
      testDescription: "A project deleted after the other person takes a task out",
      actions: [
        .ann(at: 10) { ann, _ in try ann.put("Book", in: nil) },
        .ben(at: 20) { ben, _ in try ben.delete("Trip") },
      ],
      bens: ["Book", "Gift", "Dishes"],
      deleted: ["Trip"]
    ),
    Race(
      testDescription: "A project deleted before the other person takes a task out",
      actions: [
        .ben(at: 10) { ben, _ in try ben.delete("Trip") },
        .ann(at: 20) { ann, _ in try ann.put("Book", in: "Garden") },
      ],
      anns: ["Garden [Dig, Book]"],
      bens: ["Gift", "Dishes"],
      deleted: ["Trip"]
    ),
    Race(
      testDescription: "A task taken out after the other person moves its project",
      actions: [
        .ann(at: 10) { ann, _ in try ann.edit("Trip") { $0.list = .owner } },
        .ben(at: 20) { ben, _ in try ben.put("Book", in: nil) },
      ],
      anns: ["Trip []", "Garden [Dig]"],
      bens: ["Book", "Gift", "Dishes"]
    ),
    Race(
      testDescription: "A task taken out before the other person moves its project",
      actions: [
        .ben(at: 10) { ben, _ in try ben.put("Book", in: nil) },
        .ann(at: 20) { ann, _ in try ann.edit("Trip") { $0.list = .owner } },
      ],
      anns: ["Trip []", "Book", "Garden [Dig]"],
      bens: ["Gift", "Dishes"]
    ),
    Race(
      testDescription: "One task put into two projects, last into that of its person",
      actions: [
        .bensOther(at: 10) { ben, _ in try ben.put("Gift", in: "Garden") },
        .ben(at: 20) { ben, _ in try ben.put("Gift", in: "Trip") },
      ],
      bens: ["Dishes", "Trip [Book, Gift]"]
    ),
    Race(
      testDescription: "One task put into two projects, last into the other person's",
      actions: [
        .ben(at: 10) { ben, _ in try ben.put("Gift", in: "Trip") },
        .bensOther(at: 20) { ben, _ in try ben.put("Gift", in: "Garden") },
      ],
      anns: ["Garden [Dig, Gift]"],
      bens: ["Dishes", "Trip [Book]"]
    ),
    Race(
      testDescription: "Tasks added by both people, and one moved up",
      actions: [
        .ann(at: 20) { ann, _ in try ann.add("Tent", in: "Trip") },
        .ben(at: 10) { ben, _ in
          try ben.add("Maps", in: "Trip")
          try ben.drag("Maps", before: "Book")
        },
        .bensOther(at: 30) { ben, _ in try ben.add("Snacks", in: "Trip") },
      ],
      bens: ["Gift", "Dishes", "Trip [Maps, Book, Tent, Snacks]"]
    ),
    Race(
      testDescription: "Hidden before the other person puts it into a project",
      actions: [
        .ben(at: 10) { ben, _ in try ben.edit("Gift") { $0.isPrivate = true } },
        .ann(at: 20) { ann, _ in try ann.put("Gift", in: "Trip") },
      ],
      bens: ["Gift", "Dishes", "Trip [Book]"],
      annSees: ["Dishes", "Trip [Book]"]
    ),
    Race(
      testDescription: "Hidden after the other person puts it into a project",
      actions: [
        .ann(at: 10) { ann, _ in try ann.put("Gift", in: "Trip") },
        .ben(at: 20) { ben, _ in try ben.edit("Gift") { $0.isPrivate = true } },
      ],
      bens: ["Gift", "Dishes", "Trip [Book]"],
      annSees: ["Dishes", "Trip [Book]"]
    ),
    Race(
      testDescription: "Taken and hidden before the other person puts it into a project",
      actions: [
        .ann(at: 10) { ann, _ in
          try ann.edit("Gift") { ($0.list, $0.isPrivate) = (.owner, true) }
        },
        .ben(at: 20) { ben, _ in try ben.put("Gift", in: "Trip") },
      ],
      anns: ["Gift", "Garden [Dig]"],
      bens: ["Dishes", "Trip [Book]"],
      benSees: ["Garden [Dig]"]
    ),
    Race(
      testDescription: "Taken and hidden after the other person puts it into a project",
      actions: [
        .ben(at: 10) { ben, _ in try ben.put("Gift", in: "Trip") },
        .ann(at: 20) { ann, _ in
          try ann.edit("Gift") { ($0.list, $0.isPrivate) = (.owner, true) }
        },
      ],
      anns: ["Gift", "Garden [Dig]"],
      bens: ["Dishes", "Trip [Book]"],
      benSees: ["Garden [Dig]"]
    ),
    Race(
      testDescription: "Hidden before another phone of its person puts it into a project",
      actions: [
        .ben(at: 10) { ben, _ in try ben.edit("Gift") { $0.isPrivate = true } },
        .bensOther(at: 20) { ben, _ in try ben.put("Gift", in: "Trip") },
      ],
      bens: ["Gift", "Dishes", "Trip [Book]"],
      annSees: ["Dishes", "Trip [Book]"]
    ),
    Race(
      testDescription: "Hidden after another phone of its person puts it into a project",
      actions: [
        .bensOther(at: 10) { ben, _ in try ben.put("Gift", in: "Trip") },
        .ben(at: 20) { ben, _ in try ben.edit("Gift") { $0.isPrivate = true } },
      ],
      bens: ["Gift", "Dishes", "Trip [Book]"],
      annSees: ["Dishes", "Trip [Book]"]
    ),
    Race(
      testDescription: "Completed while the other person puts it into a project",
      actions: [
        .ben(at: 10) { ben, _ in try ben.complete("Dishes") },
        .ann(at: 20) { ann, _ in try ann.put("Dishes", in: "Trip") },
      ],
      bens: ["Gift", "Trip [Book, Dishes *]"]
    ),
    Race(
      testDescription: "Given a due date while the other person puts it into a project",
      actions: [
        .ben(at: 10) { ben, _ in try ben.put("Dishes", in: "Trip") },
        .ann(at: 20) { ann, _ in
          try ann.edit("Dishes") { ($0.due, $0.notifyWhenDue) = (Due(at: first), true) }
        },
      ],
      bens: ["Gift", "Trip [Book, Dishes]"]
    ),
  ]

  // The phones act before any of them syncs again, then sync in either order.
  @Test(arguments: races, [false, true])
  func everyPhoneShowsTheSame(race: Race, lastSyncsFirst: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      ann.time.set(-40)
      try ann.addProject("Garden", "Dig", to: .owner)
      ben.time.set(-30)
      try ben.addProject("Trip", "Book", to: .second)
      ann.time.set(-20)
      try ann.add("Dishes", to: .second)
      ben.time.set(-10)
      try ben.add("Gift", to: .second)
      #expect(try await server.settle(ann, ben, other) == [])

      for action in race.actions {
        let phone =
          switch action.phone {
          case .ann: ann
          case .ben: ben
          case .bensOther: other
          }
        phone.time.set(action.time)
        try action.act(phone, UUID())
      }
      try await settle(server, lastSyncsFirst ? [other, ben, ann] : [ann, ben, other])

      for phone in [ann, ben, other] {
        #expect(try phone.shown(.owner) == (phone.isAnns ? race.anns : race.benSees ?? race.anns))
        #expect(try phone.shown(.second) == (phone.isAnns ? race.annSees ?? race.bens : race.bens))
        #expect(try phone.shownCompleted(.owner).isEmpty)
        #expect(try phone.shownCompleted(.second) == race.bensCompleted)
        #expect(try phone.deleted(.owner) + phone.deleted(.second) == race.deleted)
        let tasks = try Person.allCases.flatMap { try phone.list(of: $0).all }
        #expect(tasks.allSatisfy { $0.project == nil || $0.due == nil })
      }
    }
  }

  // Ann's phone gets a task that Ben's other phone put into a project, before it hears that he hid that. It
  // shows the task nowhere, and drops it once a phone of his has given it the project's mark.
  @Test func aTaskThatMissedItsProjectsHidingShowsNowhere() async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addProject("Trip", "Book", to: .second)
      #expect(try await server.settle(ben, ann, other) == [])
      ben.time.set(10)
      try ben.edit("Trip") { $0.isPrivate = true }
      other.time.set(20)
      try other.add("Tent", in: "Trip")
      for phone in [other, ann] { #expect(await phone.sync() == .synced) }
      #expect(try ann.shown(.second) == ["Trip [Book, Tent]"])

      for phone in [ben, ann] { #expect(await phone.sync() == .synced) }
      #expect(try ann.shown(.second).isEmpty)
      #expect(try ann.records().map { $0.string(.title) } == ["Tent"])
      try ben.household.settleProjects()
      for phone in [ben, ann, other] { #expect(await phone.sync() == .synced) }
      #expect(try ann.records().isEmpty)
      for phone in [ben, other] { #expect(try phone.shown(.second) == ["Trip [Book, Tent]"]) }
    }
  }

  // Ann adds a task to Ben's project and deletes that, while he hides it. Her phone hears no more of the project, so
  // the task shows on the list to both, as one does that she adds to a hidden one, and stays out when he puts the
  // project back.
  @Test(arguments: [false, true])
  func aTaskDeletedWithAHiddenProjectShowsToBoth(isHiddenLast: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addProject("Trip", "Book", to: .second)
      #expect(try await server.settle(ben, ann, other) == [])
      ann.time.set(isHiddenLast ? 10 : 20)
      try ann.add("Tent", in: "Trip")
      try ann.delete("Trip")
      ben.time.set(isHiddenLast ? 20 : 10)
      try ben.edit("Trip") { $0.isPrivate = true }
      try await settle(server, [ann, ben, other])
      for phone in [ann, ben, other] {
        #expect(try phone.shown(.second) == ["Tent"])
        #expect(try phone.deleted(.second) == (phone.isAnns ? [] : ["Trip"]))
      }
      ben.time.set(30)
      try ben.restore("Trip")
      try await settle(server, [ben, ann, other])
      for phone in [ann, ben, other] {
        #expect(try phone.shown(.second) == (phone.isAnns ? ["Tent"] : ["Tent", "Trip [Book]"]))
      }
    }
  }

  // Ann's phone gives a task its project's list again only after Ben, whose phone is offline, took the project
  // back and hid it. What he did stands, since nobody asked for what her phone wrote.
  @Test(arguments: [false, true])
  func aCopyWrittenAgainNeverUndoesALaterMove(isBenFirst: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addProject("Trip", "Book", to: .second)
      #expect(try await server.settle(ben, ann, other) == [])
      other.time.set(10)
      try other.add("Tent", in: "Trip")
      ann.time.set(20)
      try ann.edit("Trip") { $0.list = .owner }
      #expect(try await server.settle(other, ann, ben) == [])

      ben.time.set(30)
      try ben.edit("Trip") { ($0.list, $0.isPrivate) = (.second, true) }
      ann.time.set(40)
      try ann.household.settleProjects()
      try await settle(server, isBenFirst ? [ben, ann, other] : [ann, ben, other])
      #expect(try ann.records().isEmpty)
      for phone in [ben, other] { #expect(try phone.shown(.second) == ["Trip [Book, Tent]"]) }
    }
  }

  // Ann puts a task into Ben's project as he hides that, so his phone hides the task too. His other phone, which
  // hasn't heard, hides the task by itself, which doesn't show it to Ann again.
  @Test func aTaskHiddenOnBothPhonesStaysHidden() async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addProject("Trip", "Book", to: .second)
      ben.time.set(1)
      try ben.add("Gift", to: .second)
      #expect(try await server.settle(ben, ann, other) == [])
      ann.time.set(10)
      try ann.put("Gift", in: "Trip")
      ben.time.set(20)
      try ben.edit("Trip") { $0.isPrivate = true }
      other.time.set(30)
      try other.edit("Gift") { $0.isPrivate = true }

      for phone in [ann, ben] { #expect(await phone.sync() == .synced) }
      try ben.household.settleProjects()
      #expect(await ben.sync() == .synced)
      #expect(try await server.feed(of: ann).records.isEmpty)
      #expect(await other.sync() == .synced)
      #expect(try await server.feed(of: ann).records.isEmpty)
      try await settle(server, [ann, ben, other])
      for phone in [ben, other] { #expect(try phone.shown(.second) == ["Trip [Book, Gift]"]) }
    }
  }

  // Ben hides a project on one phone, and on the other, which hasn't heard, puts its task into another that is
  // hidden. Neither shows it to Ann again, even until a phone of his settles it.
  @Test(arguments: [true, false])
  func aTaskHiddenWithTwoProjectsStaysHidden(isHiddenFirst: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addProject("Trip", "Book", to: .second)
      try ben.addProject("Surprise", "Cake", to: .second, isPrivate: true)
      #expect(try await server.settle(ben, ann, other) == [])
      ben.time.set(isHiddenFirst ? 10 : 20)
      try ben.edit("Trip") { $0.isPrivate = true }
      other.time.set(isHiddenFirst ? 20 : 10)
      try other.put("Book", in: "Surprise")

      for phone in isHiddenFirst ? [ben, other] : [other, ben] {
        #expect(await phone.sync() == .synced)
      }
      #expect(try await server.feed(of: ann).records.isEmpty)
      try await settle(server, [ann, ben, other])
      #expect(try ann.records().isEmpty)
    }
  }

  // What Ben does to his gift on one phone before he hides it on the other, which hasn't heard.
  struct Hiding: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let start: @Sendable (TestPhone) throws -> Void
    let moves: [@Sendable (TestPhone) throws -> Void]
    let hide: @Sendable (TestPhone) throws -> Void
    let shown: [String]
  }

  private static let hidings: [Hiding] = [
    Hiding(
      testDescription: "Moved to the other list and back, then hidden",
      start: { try $0.add("Gift", to: .second) },
      moves: [
        { try $0.edit("Gift") { $0.list = .owner } }, { try $0.edit("Gift") { $0.list = .second } },
      ],
      hide: { try $0.edit("Gift") { $0.isPrivate = true } },
      shown: ["Gift"]
    ),
    Hiding(
      testDescription: "Put into a project and taken out, then hidden",
      start: {
        try $0.addProject("Trip", "Book", to: .second)
        $0.time.set(1)
        try $0.add("Gift", to: .second)
      },
      moves: [{ try $0.put("Gift", in: "Trip") }, { try $0.put("Gift", in: nil) }],
      hide: { try $0.edit("Gift") { $0.isPrivate = true } },
      shown: ["Gift", "Trip [Book]"]
    ),
    Hiding(
      testDescription: "Taken out of a project, then put into a hidden one",
      start: {
        try $0.addProject("Trip", "Gift", to: .second)
        $0.time.set(1)
        try $0.addProject("Surprise", "Cake", to: .second, isPrivate: true)
      },
      moves: [{ try $0.put("Gift", in: nil) }],
      hide: { try $0.put("Gift", in: "Surprise") },
      shown: ["Surprise [Cake, Gift]", "Trip []"]
    ),
    Hiding(
      testDescription: "Taken out of a hidden project, then put into one that was shown",
      start: {
        try $0.addProject("Party", "Cake", to: .second, isPrivate: true)
        $0.time.set(1)
        try $0.addProject("Surprise", "Gift", to: .second, isPrivate: true)
      },
      moves: [
        { try $0.edit("Party") { $0.isPrivate = false } },
        { try $0.edit("Gift") { ($0.project, $0.isPrivate) = (nil, true) } },
      ],
      hide: { try $0.put("Gift", in: "Party") },
      shown: ["Gift", "Surprise []", "Party [Cake]"]
    ),
  ]

  // Ann's phone never gets it once he has hidden it, whichever of his syncs first.
  @Test(arguments: hidings, [false, true])
  func aTaskHiddenOnOnePhoneStaysHidden(hiding: Hiding, isHiddenFirst: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try hiding.start(ben)
      #expect(try await server.settle(ben, ann, other) == [])
      for (index, move) in hiding.moves.enumerated() {
        ben.time.set(10 + index)
        try move(ben)
      }
      other.time.set(20)
      try hiding.hide(other)

      if !isHiddenFirst { #expect(await ben.sync() == .synced) }
      for phone in [other, ben] {
        #expect(await phone.sync() == .synced)
        let heard = try await server.feed(of: ann).records.map { $0.string(.title) }
        #expect(!heard.contains("Gift"))
      }
      try await settle(server, [ann, ben, other])
      #expect(try !ann.records().contains { $0.string(.title) == "Gift" })
      for phone in [ben, other] {
        #expect(try phone.shown(.second) == hiding.shown)
        #expect(try phone.task("Gift").isPrivate)
      }
    }
  }

  // Ann puts a task that Ben once hid into his project, and either of them takes it out again. It is still
  // from her, and she still has it.
  @Test(arguments: [false, true])
  func aTaskThatLeavesAProjectStaysAssigned(isTakenOutByAnn: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addProject("Trip", "Book", to: .second)
      try ben.add("Gift", to: .second, isPrivate: true)
      ben.time.set(10)
      try ben.edit("Gift") { $0.list = .owner }
      try await settle(server, [ben, ann, other])
      ann.time.set(20)
      try ann.put("Gift", in: "Trip")
      try await settle(server, [ann, ben, other])

      let phone = isTakenOutByAnn ? ann : ben
      phone.time.set(30)
      try phone.put("Gift", in: nil)
      try await settle(server, [ann, ben, other])
      for phone in [ann, ben, other] {
        #expect(try phone.shown(.second) == ["Gift", "Trip [Book]"])
        #expect(try phone.task("Gift").assignedBy == .owner)
        #expect(try !phone.task("Gift").isPrivate)
      }
    }
  }

  // Ben puts a task into a hidden project after Ann, whose phone is offline too, moves it or the project that it
  // was in. It goes there, and she hears nothing of what he then writes on it.
  @Test(arguments: ["its project", "it onto her list", "it into her project"], [false, true])
  func aTaskPutLastIntoAHiddenProjectGoesThere(annMoves: String, isBenFirst: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try ann.addProject("Garden", "Dig", to: .owner)
      try ben.addProject("Trip", "Book", to: .second)
      try ben.addProject("Surprise", "Cake", to: .second, isPrivate: true)
      #expect(try await server.settle(ben, ann, other) == [])
      ann.time.set(10)
      switch annMoves {
      case "its project": try ann.edit("Trip") { $0.list = .owner }
      case "it onto her list": try ann.put("Book", in: nil, on: .owner)
      default: try ann.put("Book", in: "Garden")
      }
      ben.time.set(20)
      try ben.put("Book", in: "Surprise")
      try ben.edit("Book") { $0.note = "For her birthday" }

      for phone in isBenFirst ? [ben, ann] : [ann, ben] { #expect(await phone.sync() == .synced) }
      let heard = try await server.feed(of: ann).records.map { $0.string(.title) }
      #expect(!heard.contains("Book"))
      try await settle(server, [ann, ben, other])
      #expect(try !ann.records().contains { $0.string(.title) == "Book" })
      for phone in [ben, other] {
        #expect(try phone.shown(.second).contains("Surprise [Cake, Book]"))
      }
    }
  }

  // Whatever Ben does with it and its tasks, Ann's phone hears of nothing, not even that something changed.
  @Test func aPrivateProjectNeverReachesTheOtherPhone() async throws {
    try await withPhones { server, ann, ben, other in
      try ben.add("Rake", to: .second)
      #expect(try await server.settle(ben, ann, other) == [])
      let tag = try await server.feedTag(of: ann)

      let actions: [@Sendable () throws -> Void] = [
        {
          try ben.addProject("Party", to: .second, repeats: daily(.every), isPrivate: true)
        },
        { try ben.add("Cake", in: "Party", "Candles") },
        { try ben.add("Songs", in: "Party") },
        { try ben.add("Gift", to: .second, isPrivate: true) },
        { try ben.put("Gift", in: "Party") },
        { try ben.edit("Gift") { $0.note = "The blue one" } },
        { try ben.drag("Gift", before: "Cake") },
        { try ben.check("Candles", of: "Cake") },
        { try ben.complete("Gift") },
        { try ben.complete("Party") },
        { try ben.household.setCompleted(ben.task("Party").id, false) },
        { try ben.edit("Party") { $0.title = "Surprise party" } },
        { try ben.delete("Songs") },
        { try ben.restore("Songs") },
        { try ben.edit("Songs") { ($0.project, $0.isPrivate) = (nil, true) } },
        { try ben.delete("Surprise party") },
        { try ben.restore("Surprise party") },
        { try ben.delete("Surprise party") },
      ]
      for (index, action) in actions.enumerated() {
        ben.time.set(index + 1)
        try action()
        try await settle(server, [ben, ann, other])
        #expect(try ann.records().map { $0.string(.title) } == ["Rake"])
        #expect(try await server.feedTag(of: ann) == tag)
      }
      #expect(try await server.feed(of: ann).removed.isEmpty)
    }
  }

  // A project turns private with its tasks, and a visible task goes into it, each of which leaves Ann's phone
  // with nothing but that they are gone. Both come back once Ben shows the project.
  @Test func aProjectTurnsPrivateAndThenVisible() async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addProject("Party", "Cake", "Songs", to: .second)
      ben.time.set(1)
      try ben.add("Gift", to: .second)
      ben.time.set(2)
      try ben.delete("Songs")
      #expect(try await server.settle(ben, ann, other) == [])
      #expect(try ann.records().count == 4)

      ben.time.set(10)
      try ben.edit("Party") { $0.isPrivate = true }
      try await settle(server, [ben, ann, other])
      #expect(try ann.records().map { $0.string(.title) } == ["Gift"])
      ben.time.set(20)
      try ben.put("Gift", in: "Party")
      try await settle(server, [ben, ann, other])
      #expect(try ann.records().isEmpty)
      let tag = try await server.feedTag(of: ann)
      other.time.set(30)
      try other.edit("Gift") { $0.title = "Blue scarf" }
      try other.restore("Songs")
      try await settle(server, [other, ann, ben])
      #expect(try await server.feedTag(of: ann) == tag)

      ben.time.set(40)
      try ben.edit("Party") { $0.isPrivate = false }
      try await settle(server, [ben, ann, other])
      for phone in [ann, ben, other] {
        #expect(try phone.shown(.second) == ["Party [Cake, Songs, Blue scarf]"])
      }
    }
  }

  // Ben's phone has the build before projects, which shows their tasks loose and syncs all the same. The
  // update's migration has the phone reconcile, which brings what it left out.
  @Test func anOlderBuildSyncsAndGetsTheProjectsOnceUpdated() async throws {
    try await withPhones { server, ann, ben, other in
      ben.link.hide([.task: [.isProject, .project, .turnChecks, .deletedTasks]])
      // His phone can't match its feed, which holds fields it doesn't know.
      func settle() async throws {
        for phone in [ben, ann, other, ben] { #expect(await phone.sync() == .synced) }
        #expect(try await server.settle(ann, other) == [])
      }
      try ann.addProject("Trip", "Book", "Tent", to: .second)
      ann.time.set(1)
      try ann.addProject("Chores", "Mop", to: .second, repeats: daily(.move))
      try await settle()
      #expect(try ben.shown(.second).sorted() == ["Book", "Chores", "Mop", "Tent", "Trip"])
      ben.time.set(10)
      try ben.complete("Book")
      try ben.edit("Tent") { $0.note = "The green one" }
      try ben.complete("Mop")
      ben.time.set(11)
      try ben.complete("Chores")
      try await settle()
      for phone in [ann, other] {
        // It leaves the task as it was, which its next turn then has done.
        #expect(try phone.shown(.second) == ["Chores [Mop *]", "Trip [Book *, Tent]"])
        #expect(try phone.task("Tent").note == "The green one")
      }

      ann.time.set(20)
      try ann.delete("Trip")
      ann.time.set(30)
      try ann.restore("Trip")
      try await settle()
      ben.link.hide([:])
      try ben.store.edit { edit in try SyncTables.reconcile(in: edit.db) }
      #expect(try await server.settle(ben, ann, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.shown(.second) == ["Chores [Mop *]", "Trip [Book *, Tent]"])
      }
    }
  }
}

// The turns of a repeating project as phones change it apart.
@Suite(.timeLimit(.minutes(5)))
struct RepeatingProjectTests {
  // Ben's, which Ann assigned him, due in an hour.
  private static func addChores(by ann: TestPhone, missed: RepeatRule.Missed = .every) throws {
    try ann.addProject("Chores", "Mop", to: .second, repeats: daily(missed))
    ann.time.set(1)
    try ann.add("Pack", in: "Chores", "Towels", "Hats")
    ann.time.set(2)
    try ann.add("Shop", in: "Chores")
  }

  // What Ann's phone checked off before Ben checked the project off was for the turn he did, though his phone
  // hadn't heard of it. What it did after is for the next. A task she adds goes into the next too.
  @Test(arguments: [false, true])
  func checkingItOffClearsTheOtherPersonsChecks(isBenFirst: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try Self.addChores(by: ann)
      #expect(try await server.settle(ann, ben, other) == [])
      ann.time.set(10)
      try ann.complete("Mop")
      try ann.check("Hats", of: "Pack")
      ben.time.set(20)
      try ben.complete("Shop")
      try ben.check("Towels", of: "Pack")
      try ben.complete("Chores")
      ann.time.set(30)
      try ann.complete("Shop")
      try ann.add("Dust", in: "Chores")
      try await settle(server, isBenFirst ? [ben, ann, other] : [ann, ben, other])
      for phone in [ann, ben, other] {
        #expect(try phone.task("Chores").due == Due(at: second))
        #expect(try phone.shown(.second) == ["Chores [Mop, Pack (Towels, Hats), Shop *, Dust]"])
        #expect(try phone.history("Chores") == ["20, Mop, Pack (Towels *, Hats), Shop *"])
      }

      // It comes back with what Ben's phone had checked off, for a phone that did none of it.
      other.time.set(40)
      try other.household.setCompleted(other.task("Chores").id, false)
      try await settle(server, [other, ann, ben])
      for phone in [ann, ben, other] {
        #expect(try phone.task("Chores").due == Due(at: first))
        #expect(try phone.shown(.second) == ["Chores [Mop, Pack (Towels *, Hats), Shop *, Dust]"])
        #expect(try phone.history("Chores").isEmpty)
      }
    }
  }

  // Each did some of the turn that nobody finished, and then touches the next before the phones sync again.
  @Test(arguments: ["rename", "move", "delete", "check"], [false, true])
  func bothPhonesKeepOneOfATurnThatNobodyFinished(change: String, isBenFirst: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try Self.addChores(by: ann, missed: .move)
      ann.time.set(10)
      try ann.complete("Mop")
      #expect(try await server.settle(ann, ben, other) == [])
      ben.time.set(20)
      try ben.check("Hats", of: "Pack")
      #expect(try await server.settle(ben, ann, other) == [])

      let missed = "missed, Mop *, Pack (Towels, Hats *), Shop"
      for phone in [ann, ben, other] {
        phone.time.set(dayLater)
        #expect(try phone.shown(.second) == ["Chores [Mop, Pack (Towels, Hats), Shop]"])
        #expect(try phone.history("Chores") == [missed])
      }
      try ann.complete("Mop")
      ben.time.set(dayLater + 10)
      switch change {
      case "rename": try ben.edit("Pack") { $0.title = "Pack the car" }
      case "move": try ben.put("Pack", in: nil)
      case "delete": try ben.delete("Pack")
      default: try ben.check("Towels", of: "Pack")
      }
      try await settle(server, isBenFirst ? [ben, ann, other] : [ann, ben, other])
      let shown =
        switch change {
        case "rename": ["Chores [Mop *, Pack the car (Towels, Hats), Shop]"]
        case "move": ["Pack (Towels, Hats)", "Chores [Mop *, Shop]"]
        case "delete": ["Chores [Mop *, Shop]"]
        default: ["Chores [Mop *, Pack (Towels *, Hats), Shop]"]
        }
      for phone in [ann, ben, other] {
        #expect(try phone.shown(.second) == shown)
        #expect(try phone.history("Chores") == [missed])
      }
    }
  }

  // Ben checks the project off, and Ann skips the same turn later, not having heard. What her phone kept of the
  // turn that she skipped doesn't replace what his did.
  @Test(arguments: [false, true])
  func aTurnThatTheOtherPersonSkippedToGetsItsChecksBack(isBenFirst: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try Self.addChores(by: ann)
      ann.time.set(5)
      try ann.complete("Shop")
      #expect(try await server.settle(ann, ben, other) == [])
      ben.time.set(10)
      try ben.complete("Mop")
      try ben.complete("Chores")
      ann.time.set(20)
      try ann.skip("Chores")
      try await settle(server, isBenFirst ? [ben, ann, other] : [ann, ben, other])
      other.time.set(30)
      try other.household.setCompleted(other.task("Chores").id, false)
      try await settle(server, [other, ann, ben])
      for phone in [ann, ben, other] {
        #expect(try phone.shown(.second) == ["Chores [Mop *, Pack (Towels, Hats), Shop *]"])
      }
    }
  }

  // Ann checks the project off while Ben, whose phone hasn't heard, takes a task out and deletes another. The
  // turn's entry has them all, and its checks come back to those still in it.
  @Test(arguments: [false, true])
  func aTaskThatLeavesMeanwhileStaysInTheHistory(isBenFirst: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try Self.addChores(by: ann)
      ann.time.set(5)
      for title in ["Mop", "Shop"] { try ann.complete(title) }
      #expect(try await server.settle(ann, ben, other) == [])
      ann.time.set(10)
      try ann.complete("Chores")
      ben.time.set(20)
      try ben.put("Pack", in: nil)
      try ben.delete("Shop")
      try await settle(server, isBenFirst ? [ben, ann, other] : [ann, ben, other])
      for phone in [ann, ben, other] {
        #expect(try phone.shown(.second) == ["Pack (Towels, Hats)", "Chores [Mop]"])
        #expect(try phone.history("Chores") == ["10, Mop *, Pack (Towels, Hats), Shop *"])
      }
      ben.time.set(30)
      try ben.household.setCompleted(ben.task("Chores").id, false)
      try ben.restore("Shop")
      try await settle(server, [ben, ann, other])
      for phone in [ann, ben, other] {
        #expect(try phone.shown(.second) == ["Pack (Towels, Hats)", "Chores [Mop *, Shop *]"])
      }
    }
  }
}
