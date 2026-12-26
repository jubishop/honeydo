import AppSync
import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync

// A task as the app shows it.
public struct TaskItem: Identifiable, Hashable, Sendable {
  // What someone may do with a task.
  public enum Access: Sendable {
    // One on their own list: everything.
    case manage
    // One they assigned to the other person: edit or withdraw it.
    case correct
    // One of the other person's own.
    case read
  }

  public let id: UUID
  public let title: String
  public let note: String
  // Whose list it is on.
  public let list: Person
  // Who assigned it, or nil for one that its person added.
  public let assignedBy: Person?
  // Whether it is hidden from the other person.
  public let isPrivate: Bool
  public let start: Due?
  public let due: Due?
  // Nil when it has none, or when it hasn't reached this phone yet.
  public let photo: TaskPhoto?
  // Milliseconds since the Unix epoch, or nil while it is open.
  let completedAt: Int?
  let position: String
  // Whether to notify its person when it starts, when it is due, and at another time.
  let notifyWhenStarts: Bool
  let notifyWhenDue: Bool
  let notifyAt: Int?

  public var isCompleted: Bool { completedAt != nil }

  // Whether it is still to start, and so waits apart from its list.
  func isWaiting(at now: Date, in calendar: Calendar) -> Bool {
    !isCompleted && start?.isAhead(of: now, in: calendar) == true
  }

  func access(for person: Person) -> Access {
    if list == person { return .manage }
    return assignedBy == person ? .correct : .read
  }

  // The task a record holds, or nil for one that was deleted or that the phone doesn't have all of
  // yet, such as one whose title is still to come. `photos` are the addresses of those it holds.
  init?(_ record: SyncRecord, holding photos: Set<String>) {
    guard !record.deleted, record.fields[.title] != nil,
      let list = record.id(.list).flatMap(Person.init(id:))
    else { return nil }
    id = record.id
    title = record.string(.title)
    note = record.string(.note)
    self.list = list
    assignedBy = record.id(.assignedBy).flatMap(Person.init(id:))
    isPrivate = record.isPrivate
    start = Due(record.value(.start))
    due = Due(record.value(.due))
    let address = record.string(.photo)
    photo = photos.contains(address) ? .held(address) : nil
    completedAt = record.integer(.completedAt)
    position = record.string(.position)
    notifyWhenStarts = record.bool(.notifyWhenStarts)
    notifyWhenDue = record.bool(.notifyWhenDue)
    notifyAt = record.integer(.notifyAt)
  }
}

// One person's list, as of some time.
public struct TaskList: Equatable, Sendable {
  // The open tasks that have started or have no start date, in the order its person gave them.
  public let open: [TaskItem]
  // The open tasks that are still to start, the soonest first.
  public let upcoming: [TaskItem]
  // The latest completed first.
  public let completed: [TaskItem]

  init(_ tasks: [TaskItem], at now: Date, in calendar: Calendar) {
    let ordered = tasks.filter { !$0.isCompleted }
      .sorted { ($0.position, $0.id.uuidString) > ($1.position, $1.id.uuidString) }
    open = ordered.filter { !$0.isWaiting(at: now, in: calendar) }
    // Those that start together keep the order they will have on the list.
    upcoming = ordered.filter { $0.isWaiting(at: now, in: calendar) }
      .compactMap { task in task.start.map { (task: task, start: $0.date(in: calendar)) } }
      .sorted { $0.start < $1.start }
      .map(\.task)
    completed = tasks.filter(\.isCompleted)
      .sorted { ($0.completedAt ?? 0, $0.id.uuidString) > ($1.completedAt ?? 0, $1.id.uuidString) }
  }

  // Every task on it, whichever group shows it.
  var all: [TaskItem] { open + upcoming + completed }

  func task(_ id: UUID) -> TaskItem? { all.first { $0.id == id } }
}

extension Household {
  // A person's list as this phone holds it now, which for the other person's leaves out their private
  // tasks.
  func list(of person: Person, in db: Database) throws -> TaskList {
    let records = try RecordColumns.fetchAll(.task, where: .list, is: person.id, in: db)
    let photos = try HeldPhotos.addresses(db)
    return TaskList(records.compactMap { TaskItem($0, holding: photos) }, at: now, in: calendar)
  }
}
