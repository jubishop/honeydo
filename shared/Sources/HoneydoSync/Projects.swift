import AppSync
import Foundation

extension SyncRecord {
  // Whether it is a project, which holds tasks.
  public var isProject: Bool { bool(.isProject) }

  // The project that a task is in, by its ID. A project is never in another.
  public var projectID: UUID? { isProject ? nil : id(.project) }

  // The tasks that went with a deleted project, or none when an older build deleted it.
  public var tasksDeletedAlong: Set<UUID> {
    // A phone that hadn't heard that one was skipped can have written `deleted` since, with these or without.
    guard isDeleted, let deletion = fields[isSkipped ? .skipped : .deleted]?.clock,
      let tasks = fields[.deletedTasks], tasks.clock >= deletion
    else { return [] }
    return Set(ids(.deletedTasks))
  }

  public var turnChecks: TurnChecks { TurnChecks(value(.turnChecks)) ?? TurnChecks() }
}

// What was checked off of a task in the latest turns of its project, by when each ended. A build from before the
// server went by them left out those that it had nothing checked off in.
public struct TurnChecks: Hashable, Sendable {
  public struct Turn: Hashable, Sendable {
    // When the turn was done, as the project's `History` has it, or a time by which one that nobody did had
    // ended.
    public let done: Int
    // When the task was completed, or nil when it was open as the turn ended.
    public let completedAt: Int?
    // Who completed it, when that is known.
    public let completer: Person?
    // The items of its checklist that were checked off.
    public let checked: Set<UUID>
  }

  // Those that were done, which putting the project back restores: as many as a `History` can, the latest last.
  public private(set) var turns: [Turn] = []
  // Those that were skipped or made way for the next, as many again. They tell the server who completed the task
  // in them, and that they ended. That build leaves them out of what it writes.
  private var passed: [Turn] = []

  // All of them.
  public var ended: [Turn] { turns + passed }

  public init() {}

  public subscript(done: Int) -> Turn? { turns.last { $0.done == done } }

  public mutating func add(
    _ done: Int,
    completedAt: Int?,
    completer: Person?,
    checked: Set<UUID>
  ) {
    let turn = Turn(done: done, completedAt: completedAt, completer: completer, checked: checked)
    turns = Array((turns + [turn]).suffix(History.undoable))
  }

  // Adds one that ended by a time with nobody doing it.
  public mutating func pass(_ end: Int, completedAt: Int?, completer: Person?) {
    let turn = Turn(done: end, completedAt: completedAt, completer: completer, checked: [])
    passed = Array((passed + [turn]).suffix(History.undoable))
  }

  public mutating func remove(_ done: Int) { turns.removeAll { $0.done == done } }

  // Nil for what isn't one.
  public init?(_ value: FieldValue) {
    guard case .object(let members) = value else { return nil }
    guard let turns = members[Self.key] else {
      guard members.isEmpty else { return nil }
      return
    }
    guard let turns = Self.turns(turns),
      let passed = Self.turns(members[Self.passedKey] ?? .array([]))
    else { return nil }
    (self.turns, self.passed) = (turns, passed)
  }

  private static func turns(_ json: JSONValue) -> [Turn]? {
    guard case .array(let members) = json else { return nil }
    var turns: [Turn] = []
    for member in members {
      guard let turn = Turn(member) else { return nil }
      turns.append(turn)
    }
    return turns
  }

  private static let key = "turns"
  private static let passedKey = "passed"

  public var value: FieldValue {
    var members = [Self.key: JSONValue.array(turns.map(\.json))]
    if !passed.isEmpty { members[Self.passedKey] = .array(passed.map(\.json)) }
    return .object(members)
  }
}

extension TurnChecks.Turn {
  private static let done = "done"
  private static let checked = "checked"

  fileprivate init?(_ json: JSONValue) {
    guard case .object(let members) = json, case .integer(let done)? = members[Self.done],
      case .array(let items)? = members[Self.checked]
    else { return nil }
    self.done = done
    switch members[FieldName.completedAt.rawValue] {
    case nil: completedAt = nil
    case .integer(let time): completedAt = time
    default: return nil
    }
    switch members[FieldName.completedBy.rawValue] {
    case nil: completer = nil
    case .string(let text):
      guard let person = UUID(uuidString: text).flatMap(Person.init(id:)) else { return nil }
      completer = person
    default: return nil
    }
    var checked: Set<UUID> = []
    for item in items {
      guard case .string(let text) = item, let id = UUID(uuidString: text) else { return nil }
      checked.insert(id)
    }
    self.checked = checked
  }

  fileprivate var json: JSONValue {
    var members: [String: JSONValue] = [
      Self.done: .integer(done), Self.checked: JSONValue(.idSet(checked)),
    ]
    if let completedAt { members[FieldName.completedAt.rawValue] = .integer(completedAt) }
    if let completer { members[FieldName.completedBy.rawValue] = JSONValue(.id(completer.id)) }
    return .object(members)
  }
}
