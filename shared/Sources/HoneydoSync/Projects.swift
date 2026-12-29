import AppSync
import Foundation

extension SyncRecord {
  // Whether it is a project, which holds tasks.
  public var isProject: Bool { bool(.isProject) }

  // The project that a task is in, by its ID. A project is never in another.
  public var projectID: UUID? { isProject ? nil : id(.project) }

  // The tasks that went with a deleted project, or none when an older build deleted it.
  public var tasksDeletedAlong: Set<UUID> {
    guard isDeleted, let deletion = fields[.deleted]?.clock, let tasks = fields[.deletedTasks],
      tasks.clock == deletion
    else { return [] }
    return Set(ids(.deletedTasks))
  }

  public var turnChecks: TurnChecks { TurnChecks(value(.turnChecks)) ?? TurnChecks() }
}

// What was checked off of a task in the latest turns done of its project, by when each was, which putting the
// project back restores. One with nothing checked off isn't here.
public struct TurnChecks: Hashable, Sendable {
  public struct Turn: Hashable, Sendable {
    // When the turn was done, as the project's `History` has it.
    public let done: Int
    // When the task was completed, or nil when only items of its checklist were checked off.
    public let completedAt: Int?
    // Who completed it, when that is known.
    public let completer: Person?
    // The items of its checklist that were checked off.
    public let checked: Set<UUID>
  }

  // As many as a `History` can restore, the latest last.
  public private(set) var turns: [Turn] = []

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

  public mutating func remove(_ done: Int) { turns.removeAll { $0.done == done } }

  // Nil for what isn't one.
  public init?(_ value: FieldValue) {
    guard case .object(let members) = value else { return nil }
    guard let turns = members[Self.key] else {
      guard members.isEmpty else { return nil }
      return
    }
    guard case .array(let turns) = turns else { return nil }
    for turn in turns {
      guard let turn = Turn(turn) else { return nil }
      self.turns.append(turn)
    }
  }

  private static let key = "turns"

  public var value: FieldValue { .object([Self.key: .array(turns.map(\.json))]) }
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
