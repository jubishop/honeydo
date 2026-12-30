import AppSync
import AppSyncHarness
import AppSyncPhone
import AppSyncServer
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

// What every two edits that hide, show, or move a task come to when two phones make them apart. A task that
// its person hid last reaches nobody else, and any other reaches both people.
@Suite(.timeLimit(.minutes(5)))
struct HidingTests {
  // Where a task of Ben's is before the edits.
  enum Start: CaseIterable {
    // On his list, where he added it.
    case own
    // Back there from Ann's.
    case takenBack
    // On his list, from Ann.
    case assigned
    // In a project of his that both see.
    case inProject
  }

  enum Edit: CaseIterable {
    case hide
    case show
    case take
    case takeHidden
    case assign
    case putIntoHiddenProject
    case takeOut
    case takeOutHidden
  }

  // Who makes the first edit, and who the second. Ben's phones are alike.
  enum Phones: CaseIterable { case annThenBen, benThenAnn, bensBoth }

  // What an edit did to a task.
  struct Change {
    let person: Person
    // The list it chose, or nil when it left that alone.
    var list: Person?
    // Whether it hid the task on the person's own list, or nil when it said nothing of that.
    var isHiding: Bool?
  }

  // Each pair of edits has a task of its own, all of them in one run.
  private static let pairs = Edit.allCases.flatMap { first in Edit.allCases.map { (first, $0) } }

  @Test(arguments: Start.allCases, Phones.allCases)
  func aTaskReachesNobodyElseOnceItsPersonHidIt(start: Start, phones: Phones) async throws {
    for isLastFirst in [false, true] {
      try await withPhones { server, ann, ben, other in
        try await Self.begin(start, server, ann, ben, other)
        var changes: [String: [Change]] = [:]
        let editors =
          switch phones {
          case .annThenBen: [ann, ben]
          case .benThenAnn: [ben, ann]
          case .bensBoth: [ben, other]
          }
        for (index, phone) in editors.enumerated() {
          phone.time.set(10 * (index + 1))
          // As it was before these edits, each of another task.
          let tasks = try phone.tasks()
          for pair in Self.pairs {
            let title = Self.title(pair)
            guard index == 0 || changes[title] != nil,
              let task = tasks[title],
              let change = try phone.make(index == 0 ? pair.0 : pair.1, to: task, among: tasks)
            else {
              changes[title] = nil
              continue
            }
            changes[title, default: []].append(change)
          }
        }
        let order = isLastFirst ? [other, ben, ann] : [ann, ben, other]
        for _ in 0..<2 {
          // A phone may take a task out of a project that is hidden from it as its sync ends, which the next one
          // sends.
          _ = try await server.settle(order[0], order[1], order[2])
          #expect(try await server.settle(order[0], order[1], order[2]) == [])
          for phone in order { try phone.household.settleProjects() }
        }

        for (phone, viewer) in [(ann, Person.owner), (ben, .second), (other, .second)] {
          let records = Dictionary(grouping: try phone.records()) { $0.string(.title) }
          for (title, changes) in changes {
            let run = Comment(rawValue: "\(title), \(isLastFirst)")
            let choice = changes.last { $0.list != nil }
            let person = choice?.list ?? .second
            let isAssigned = choice.map { $0.list != $0.person } ?? (start == .assigned)
            let mark = changes.last { $0.person == person && $0.isHiding != nil }
            let isHidden = !isAssigned && mark?.isHiding == true
            let task = records[title]?.first
            #expect((task == nil) == (isHidden && viewer != person), run)
            guard let task else { continue }
            #expect(task.id(.list) == person.id, run)
            #expect(task.isPrivate == isHidden, run)
            #expect((task.assigner != nil) == isAssigned, run)
          }
        }
      }
    }
  }

  private static func title(_ pair: (Edit, Edit)) -> String { "\(pair.0), then \(pair.1)" }

  // Gives each person a hidden project, and Ben the tasks.
  private static func begin(
    _ start: Start,
    _ server: TestServer,
    _ ann: TestPhone,
    _ ben: TestPhone,
    _ other: TestPhone
  ) async throws {
    for (phone, list) in [(ann, Person.owner), (ben, .second)] {
      phone.time.set(-50)
      try phone.add("Secret", to: list, isPrivate: true) { $0.isProject = true }
    }
    try ben.add("Trip", to: .second) { $0.isProject = true }
    let trip = try ben.task("Trip").id
    let adder = start == .assigned ? ann : ben
    adder.time.set(-40)
    for title in pairs.map(title) {
      try adder.add(title, to: .second) { if start == .inProject { $0.project = trip } }
    }
    if start == .takenBack {
      for (time, list) in [(-30, Person.owner), (-20, .second)] {
        ben.time.set(time)
        for (title, task) in try ben.tasks() where title != "Secret" && title != "Trip" {
          try ben.save(task) { $0.list = list }
        }
      }
    }
    #expect(try await server.settle(ann, ben, other) == [])
  }
}

extension TestPhone {
  // Every task that the phone shows, by its title.
  fileprivate func tasks() throws -> [String: TaskItem] {
    let tasks = try Person.allCases.flatMap { try list(of: $0).all }
    return Dictionary(uniqueKeysWithValues: tasks.map { ($0.title, $0) })
  }

  fileprivate func save(_ task: TaskItem, _ change: (inout TaskDraft) -> Void) throws {
    let opened = TaskDraft(task, for: isAnns ? .owner : .second)
    var draft = opened
    change(&draft)
    try household.save(draft, over: opened, to: task.id)
  }

  // Makes an edit as the task's form would, or returns nil when that doesn't offer it.
  fileprivate func make(
    _ edit: HidingTests.Edit,
    to task: TaskItem,
    among tasks: [String: TaskItem]
  ) throws -> HidingTests.Change? {
    let person = isAnns ? Person.owner : .second
    let isOwn = task.list == person && task.assignedBy == nil
    let isInProject = task.project != nil
    var change = HidingTests.Change(person: person)
    var project: UUID?
    switch edit {
    case .hide where isOwn && !isInProject && !task.isPrivate: change.isHiding = true
    case .show where isOwn && !isInProject && task.isPrivate: change.isHiding = false
    case .take where task.list != person: (change.list, change.isHiding) = (person, false)
    case .takeHidden where task.list != person: (change.list, change.isHiding) = (person, true)
    case .assign where task.list == person: change.list = person.other
    case .putIntoHiddenProject where isOwn && !task.isPrivate:
      project = try #require(tasks["Secret"]).id
      (change.list, change.isHiding) = (person, true)
    case .takeOut where isOwn && isInProject: (change.list, change.isHiding) = (person, false)
    case .takeOutHidden where isOwn && isInProject:
      (change.list, change.isHiding) = (person, true)
    default: return nil
    }
    try save(task) {
      ($0.list, $0.project) = (change.list ?? person, project)
      $0.isPrivate = change.isHiding ?? false
    }
    return change
  }
}
