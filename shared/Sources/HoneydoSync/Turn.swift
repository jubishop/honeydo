import AppSync
import Foundation

// The dates that a task has now: a repeating one's for one of its turns, or an ordinary one's.
public struct Turn: Hashable, Sendable {
  // The fields that hold them.
  public static let dates: [FieldName] = [.start, .due, .notifyAt]

  public var start: Due?
  public var due: Due?
  // Another time to notify its person, in milliseconds since the Unix epoch.
  public var notifyAt: Int?
  // The day that the schedule gave the turn, when someone moved it to another.
  public var movedFrom: Day?
  // The dates it would have if nobody had moved it, with null for none, from which later turns go on.
  // One that isn't here is the same as the turn's own.
  public var usual: [FieldName: FieldValue]

  public init(
    start: Due? = nil,
    due: Due? = nil,
    notifyAt: Int? = nil,
    movedFrom: Day? = nil,
    usual: [FieldName: FieldValue] = [:]
  ) {
    self.start = start
    self.due = due
    self.notifyAt = notifyAt
    self.movedFrom = movedFrom
    self.usual = usual
  }

  // The date that a repeat sets, from which the others keep their distance: when the task is due, or
  // with no due date, when it starts.
  public var date: Due? { due ?? start }

  // What a task's fields hold for it.
  public var values: [FieldName: FieldValue] {
    [
      .start: start?.value ?? .null, .due: due?.value ?? .null,
      .notifyAt: notifyAt.map(FieldValue.integer) ?? .null,
      .movedFrom: movedFrom.map { .string($0.text) } ?? .null,
      .usual: usual.isEmpty ? .null : .object(Self.members(usual)),
    ]
  }

  // The start, due date, and other time that an object holds as a task's fields do, or nil when one
  // isn't that.
  static func dates(in members: [String: JSONValue]) -> [FieldName: FieldValue]? {
    var dates: [FieldName: FieldValue] = [:]
    for field in Self.dates {
      switch members[field.rawValue] {
      case nil: break
      case .null: dates[field] = .null
      case .integer(let time): dates[field] = .integer(time)
      case .string(let text) where field != .notifyAt && Day(text) != nil:
        dates[field] = .string(text)
      default: return nil
      }
    }
    return dates
  }

  // An object of fields, as JSON holds it.
  fileprivate static func members(_ values: [FieldName: FieldValue]) -> [String: JSONValue] {
    Dictionary(uniqueKeysWithValues: values.map { ($0.key.rawValue, JSONValue($0.value)) })
  }

  // Takes on those of its dates that are given.
  mutating func take(_ dates: [FieldName: FieldValue]) {
    if let value = dates[.start] { start = Due(value) }
    if let value = dates[.due] { due = Due(value) }
    if let value = dates[.notifyAt] { notifyAt = Due(value)?.time }
  }
}

extension SyncRecord {
  // The dates as they were last written, which for a repeating task that nobody checked off since can
  // be of a turn that has passed. A task in a project has none, even if someone gives it some while another
  // person moves it there.
  public var writtenTurn: Turn {
    guard projectID == nil else { return Turn() }
    var turn = Turn(start: Due(value(.start)), due: Due(value(.due)), notifyAt: integer(.notifyAt))
    guard case .schedule = repeats?.basis else { return turn }
    // The day it was moved from, and the dates it would have then, go with the date it was moved to. A
    // later write of the date, such as for the next turn, leaves them behind.
    let date: [FieldName] = turn.due == nil ? [.due, .start] : [.due]
    if isAsNew(.movedFrom, as: date) { turn.movedFrom = Day(string(.movedFrom)) }
    if isAsNew(.usual, as: date), case .object(let members) = value(.usual) {
      // A later write of a start or reminder does so for that alone.
      turn.usual = (Turn.dates(in: members) ?? [:]).filter { isAsNew(.usual, as: [$0.key]) }
    }
    return turn
  }

  // Whether a field was written, and none of these others since.
  func isAsNew(_ field: FieldName, as others: [FieldName]) -> Bool {
    guard let clock = fields[field]?.clock else { return false }
    return others.allSatisfy { fields[$0].map { $0.clock <= clock } ?? true }
  }

  // When the date that a repeat sets was last written, in milliseconds since the Unix epoch.
  public var dateWritten: Int { [.due, .start].compactMap { fields[$0]?.clock.time }.max() ?? 0 }

  // The dates the task has at a time.
  public func turn(at now: Date) -> Turn { repeats?.current(writtenTurn, at: now) ?? writtenTurn }

  // When that turn took over from a missed one, or nil when its dates are the ones last written.
  public func tookOver(at now: Date) -> Date? { repeats?.tookOver(from: writtenTurn, at: now) }

  // How the task repeats, which one in a project never does.
  public var repeats: RepeatRule? { projectID == nil ? RepeatRule(value(.repeats)) : nil }

  public var history: History { History(value(.history)) ?? History() }

  // How many times the task was done, as far as its record says. An older build completes a repeating
  // task as an ordinary one, which counts too.
  public var timesDone: Int { history.done.count + (integer(.completedAt) == nil ? 0 : 1) }

  // Who did the task the last time, or nil when that is unknown or it never was.
  public var completer: Person? {
    completer(in: integer(.completedAt) == nil ? .history : .completedAt)
  }

  // Who completed the task as `completedAt` or `history` has it, or nil when an older build did, which
  // names nobody.
  public func completer(in field: FieldName) -> Person? { person(in: .completedBy, with: field) }

  // Who deleted the task, or nil when an older build did, which names nobody, or when it isn't deleted.
  public var deleter: Person? {
    isDeleted ? person(in: .deletedBy, with: isSkipped ? .skipped : .deleted) : nil
  }

  // The person that a field names, if the same write set this other one.
  func person(in field: FieldName, with other: FieldName) -> Person? {
    guard let clock = fields[other]?.clock, clock == fields[field]?.clock else { return nil }
    return id(field).flatMap(Person.init(id:))
  }
}

// The times that a repeating task was done, and what putting back the latest of them takes.
public struct History: Hashable, Sendable {
  // What a task had before a turn of it was done.
  public struct Undo: Hashable, Sendable {
    public var turn: Turn
    // Its place in the list, when finishing the turn gave it another.
    public var position: String?
    // Who had done it the time before, when that is known.
    public var completer: Person?
    // The items of its checklist that were checked off, or nil when it had none or an older build did
    // the turn.
    public var checked: Set<UUID>?

    public init(
      turn: Turn,
      position: String? = nil,
      completer: Person? = nil,
      checked: Set<UUID>? = nil
    ) {
      self.turn = turn
      self.position = position
      self.completer = completer
      self.checked = checked
    }
  }

  // How many of the latest times can restore the dates the task had. Each takes much more room than
  // a time alone, which a task done every day for years has thousands of.
  static let undoable = 10

  // Milliseconds since the Unix epoch, the latest last.
  public private(set) var done: [Int] = []
  // For the last of those, as many as there are here.
  private var undos: [Undo] = []

  public init() {}

  public mutating func add(_ time: Int, undo: Undo) {
    done.append(time)
    undos = Array((undos + [undo]).suffix(Self.undoable))
  }

  // Takes out the latest time, and returns what the task had before, unless that is no longer known.
  public mutating func removeLast() -> Undo? {
    _ = done.popLast()
    return undos.popLast()
  }

  // Nil for what isn't a history.
  public init?(_ value: FieldValue) {
    guard case .object(let members) = value, case .array(let times)? = members["done"],
      case .array(let undos)? = members["undo"], undos.count <= times.count
    else { return nil }
    for time in times {
      guard case .integer(let time) = time else { return nil }
      done.append(time)
    }
    for undo in undos {
      guard let undo = Undo(undo) else { return nil }
      self.undos.append(undo)
    }
  }

  public var value: FieldValue {
    .object(["done": .array(done.map(JSONValue.integer)), "undo": .array(undos.map(\.json))])
  }
}

extension History.Undo {
  fileprivate init?(_ json: JSONValue) {
    guard case .object(let members) = json, let dates = Turn.dates(in: members) else { return nil }
    turn = Turn()
    turn.take(dates)
    switch members[FieldName.movedFrom.rawValue] {
    case nil: break
    case .string(let text):
      guard let day = Day(text) else { return nil }
      turn.movedFrom = day
    default: return nil
    }
    switch members[FieldName.usual.rawValue] {
    case nil: break
    case .object(let members):
      guard let usual = Turn.dates(in: members) else { return nil }
      turn.usual = usual
    default: return nil
    }
    switch members[FieldName.position.rawValue] {
    case nil: position = nil
    case .string(let place): position = place
    default: return nil
    }
    switch members[FieldName.completedBy.rawValue] {
    case nil: break
    case .string(let text):
      guard let person = UUID(uuidString: text).flatMap(Person.init(id:)) else { return nil }
      completer = person
    default: return nil
    }
    switch members[Self.checked.rawValue] {
    case nil: break
    case .array(let items):
      var checked: Set<UUID> = []
      for item in items {
        guard case .string(let text) = item, let id = UUID(uuidString: text) else { return nil }
        checked.insert(id)
      }
      self.checked = checked
    default: return nil
    }
  }

  // Holds the checked items.
  private static let checked: FieldName = "checked"

  // Leaves out what the task had none of.
  fileprivate var json: JSONValue {
    var members = turn.values.filter { $0.value != .null }
    if let position { members[.position] = .string(position) }
    if let completer { members[.completedBy] = .id(completer.id) }
    if let checked { members[Self.checked] = .idSet(checked) }
    return .object(Turn.members(members))
  }
}
