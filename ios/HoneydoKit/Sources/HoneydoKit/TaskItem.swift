import AppSync
import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync

// A task as the app shows it.
public struct TaskItem: Identifiable, Hashable, Sendable {
  // The project that a task is in.
  public struct Project: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let title: String
  }

  public let id: UUID
  // Whether it is a project, which holds tasks in place of a checklist.
  public let isProject: Bool
  // The tasks of a project, in the order that either person gave them. One that is done stays in its place.
  public let tasks: [TaskItem]
  // Nil for one that is on a list by itself.
  public let project: Project?
  public let title: String
  public let note: String
  // Whose list it is on.
  public let list: Person
  // Who assigned it to that person, or nil for one of their own.
  public let assignedBy: Person?
  // Whether it is hidden from the other person.
  public let isPrivate: Bool
  // For a repeating task, the dates of the turn it is on now.
  public let start: Due?
  public let due: Due?
  public let repeats: RepeatRule?
  // How many turns of a repeating task there are to do, when each one missed is.
  public let countToDo: Int
  // When a repeating task was done, in milliseconds since the Unix epoch, the latest last. An ordinary
  // task has some once it no longer repeats.
  public let timesDone: [Int]
  // What was checked off in each of its past turns.
  let itemHistory: ItemHistory
  // In the order that either person gave it.
  public let checklist: [ChecklistItem]
  // Nil when it has none, or when it hasn't reached this phone yet.
  public let photo: TaskPhoto?
  // Who did it the last time, or nil when that is unknown, as from an older build.
  let completedBy: Person?
  // Milliseconds since the Unix epoch, or nil while it is open.
  let completedAt: Int?
  let position: String
  // Whether to notify its person when it starts, when it is due, and at another time.
  let notifyWhenStarts: Bool
  let notifyWhenDue: Bool
  let notifyAt: Int?
  // The day that a repeating task's schedule gave the turn it is on, when someone moved that.
  let movedFrom: Day?
  // The dates that later turns go on from in place of that one's, or empty for the same.
  let usual: [FieldName: FieldValue]
  // When a missed turn next makes way for another or adds to it, or nil when that takes an edit.
  let nextTurn: Date?

  public var isCompleted: Bool { completedAt != nil }

  // Whether it is one to do again that was done before, so Completed shows the last time.
  public var wasDone: Bool { repeats != nil && !timesDone.isEmpty }

  // Whether another turn comes after the one it is on, to which someone can skip.
  public var hasNext: Bool { repeats != nil && !isCompleted }

  // How many times a repeating task was done, or nil when it never was.
  var timesDoneLabel: String? {
    switch timesDone.count {
    case 0: nil
    case 1: "Done 1 time"
    default: "Done \(timesDone.count) times"
    }
  }

  // How many turns there are to do, when that is more than one.
  public var countLabel: String? { countToDo > 1 ? "\(countToDo) to do" : nil }

  // How many of its items are checked off, such as "2 of 5", or nil without a checklist.
  public var checklistLabel: String? {
    guard !checklist.isEmpty else { return nil }
    return "\(checklist.count(where: \.isChecked)) of \(checklist.count)"
  }

  // How many of a project's tasks are done, such as "1 of 3", or nil without any.
  public var tasksLabel: String? {
    guard !tasks.isEmpty else { return nil }
    return "\(tasks.count(where: \.isCompleted)) of \(tasks.count)"
  }

  var turn: Turn {
    Turn(start: start, due: due, notifyAt: notifyAt, movedFrom: movedFrom, usual: usual)
  }

  // Whether it is still to start, and so waits apart from its list.
  func isWaiting(at now: Date, in calendar: Calendar) -> Bool {
    !isCompleted && start?.isAhead(of: now, in: calendar) == true
  }

  // The task that a record holds, or nil for one that was deleted or that the phone doesn't have all of
  // yet, such as one whose title is still to come. `photos` are the addresses of those it holds.
  init?(_ held: HeldTask, holding photos: Set<String>, at now: Date) {
    let (record, project) = (held.record, held.project)
    guard !record.deleted, record.fields[.title] != nil, let list = held.list else { return nil }
    id = record.id
    isProject = record.isProject
    tasks = held.tasks.compactMap { task in
      TaskItem(HeldTask(task, in: record), holding: photos, at: now)
    }
    self.project = project.map { Project(id: $0.id, title: $0.string(.title)) }
    title = record.string(.title)
    note = record.string(.note)
    self.list = list
    // Until a phone settles it, a task of a project that moved still names who assigned it on the last list.
    let mover = record.id(.list) == list.id ? record : project ?? record
    assignedBy = mover.assigner.flatMap(Person.init(id:))
    isPrivate = (project ?? record).isPrivate
    let (written, rule) = (record.writtenTurn, record.repeats)
    let turn = rule?.current(written, at: now) ?? written
    (start, due, notifyAt) = (turn.start, turn.due, turn.notifyAt)
    (movedFrom, usual) = (turn.movedFrom, turn.usual)
    repeats = rule
    countToDo = rule?.countToDo(from: written, at: now) ?? 1
    nextTurn = rule?.nextChange(from: written, after: now)
    itemHistory = held.itemHistory(at: now) ?? ItemHistory()
    checklist = held.checklist(at: now)
    let address = record.string(.photo)
    photo = photos.contains(address) ? .held(address) : nil
    completedAt = held.completedAt(at: now)
    completedBy = record.completer
    let done = record.history.done
    timesDone = rule == nil && done.isEmpty ? [] : done + [completedAt].compactMap(\.self)
    position = record.string(.position)
    notifyWhenStarts = record.bool(.notifyWhenStarts)
    notifyWhenDue = record.bool(.notifyWhenDue)
  }
}

// A task that someone deleted, for as long as either person can put it back.
public struct DeletedTask: Identifiable, Hashable, Sendable {
  // How many days that is, each of 24 hours, so it ends at one moment on both people's phones.
  static let days = 30
  private static let day: TimeInterval = 86_400

  // As it is once it is put back.
  let task: TaskItem
  // Who deleted it, or nil when that is unknown, as from an older build.
  let deletedBy: Person?
  // The write that did.
  fileprivate let deletion: SyncClock

  public var id: UUID { task.id }
  public var title: String { task.title }
  public var isPrivate: Bool { task.isPrivate }

  // The project that it goes back into.
  public var project: String? { task.project?.title }

  // When it goes for good.
  var end: Date { Self.end(after: deletion) }

  private static func end(after deletion: SyncClock) -> Date {
    Date(milliseconds: deletion.time) + Double(days) * day
  }

  // How many days are left until then, the one under way included. The phone that deleted it can be
  // ahead of this one.
  func daysLeft(at now: Date) -> Int {
    min(Self.days, Int((end.timeIntervalSince(now) / Self.day).rounded(.up)))
  }

  // Whether a record is of a task that was deleted, and that someone can still put back.
  static func canRestore(_ record: SyncRecord, at now: Date) -> Bool {
    guard record.deleted, let deletion = record.fields[.deleted]?.clock else { return false }
    return end(after: deletion) > now
  }

  // The task that a record holds, or nil for one that isn't deleted, that nobody can put back any more, or
  // that the phone doesn't have all of.
  init?(_ held: HeldTask, holding photos: Set<String>, at now: Date) {
    var record = held.record
    guard Self.canRestore(record, at: now), let deletion = record.fields[.deleted]?.clock else {
      return nil
    }
    record.fields[.deleted] = nil
    guard let task = TaskItem(HeldTask(record, in: held.project), holding: photos, at: now) else {
      return nil
    }
    self.task = task
    self.deletion = deletion
    deletedBy = held.record.deleter
  }
}

// One person's list, as of some time.
public struct TaskList: Equatable, Sendable {
  // The open tasks that have started or have no start date, in the order that either person gave them.
  public let open: [TaskItem]
  // The open tasks that are still to start, the soonest first.
  public let upcoming: [TaskItem]
  // The latest done first. A repeating task that was done is here for its last time, as well as in the
  // group that its next turn is in.
  public let completed: [TaskItem]
  // Those that can still be put back, the latest deleted first.
  public let deleted: [DeletedTask]

  init(_ tasks: [TaskItem], deleted: [DeletedTask], at now: Date, in calendar: Calendar) {
    let ordered = tasks.filter { !$0.isCompleted }
      .sorted { ($0.position, $0.id.uuidString) > ($1.position, $1.id.uuidString) }
    open = ordered.filter { !$0.isWaiting(at: now, in: calendar) }
    // Those that start together keep the order they will have on the list.
    upcoming = ordered.filter { $0.isWaiting(at: now, in: calendar) }
      .compactMap { task in task.start.map { (task: task, start: $0.date(in: calendar)) } }
      .sorted { $0.start < $1.start }
      .map(\.task)
    completed = tasks.filter { $0.isCompleted || $0.wasDone }
      .compactMap { task in
        (task.completedAt ?? task.timesDone.last).map { (task: task, time: $0) }
      }
      .sorted { ($0.time, $0.task.id.uuidString) > ($1.time, $1.task.id.uuidString) }
      .map(\.task)
    self.deleted = deleted.sorted { $0.deletion > $1.deletion }
  }

  // Every task on it that isn't deleted, whichever group shows it, and those in its projects. A repeating
  // one can be here twice.
  var all: [TaskItem] { (open + upcoming + completed).flatMap { [$0] + $0.tasks } }

  // The projects on it that are still to do, as its open tasks and then the rest are in order.
  var projects: [TaskItem] { (open + upcoming).filter(\.isProject) }

  func task(_ id: UUID) -> TaskItem? { all.first { $0.id == id } }
}

// Both people's lists.
struct TaskLists: Equatable, Sendable {
  let owner: TaskList
  let second: TaskList

  subscript(_ person: Person) -> TaskList {
    switch person {
    case .owner: owner
    case .second: second
    }
  }
}

extension Household {
  // Both people's lists as this phone holds them now, which leaves out the other person's private tasks.
  func lists(in db: Database) throws -> TaskLists {
    let now = now
    var (tasks, deleted) = ([TaskItem](), [DeletedTask]())
    let photos = try HeldPhotos.addresses(db)
    for held in try heldTasks(in: db) {
      if let task = TaskItem(held, holding: photos, at: now) { tasks.append(task) }
      if let task = DeletedTask(held, holding: photos, at: now) { deleted.append(task) }
    }
    func list(of person: Person) -> TaskList {
      TaskList(
        tasks.filter { $0.list == person },
        deleted: deleted.filter { $0.task.list == person },
        at: now,
        in: calendar
      )
    }
    return TaskLists(owner: list(of: .owner), second: list(of: .second))
  }

  // One person's.
  func list(of person: Person, in db: Database) throws -> TaskList { try lists(in: db)[person] }
}
