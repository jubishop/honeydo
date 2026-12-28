import AppSync
import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync

// A task as the app shows it.
public struct TaskItem: Identifiable, Hashable, Sendable {
  public let id: UUID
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

  // How many times a repeating task was done, or nil when it never was.
  public var timesDoneLabel: String? {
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

  // When a repeating task was done, the latest first.
  public var datesDone: [Date] { timesDone.reversed().map(Date.init(milliseconds:)) }

  var turn: Turn {
    Turn(start: start, due: due, notifyAt: notifyAt, movedFrom: movedFrom, usual: usual)
  }

  // Whether it is still to start, and so waits apart from its list.
  func isWaiting(at now: Date, in calendar: Calendar) -> Bool {
    !isCompleted && start?.isAhead(of: now, in: calendar) == true
  }

  // The task a record holds, or nil for one that was deleted or that the phone doesn't have all of
  // yet, such as one whose title is still to come. `photos` are the addresses of those it holds.
  init?(_ record: SyncRecord, holding photos: Set<String>, at now: Date) {
    guard !record.deleted, record.fields[.title] != nil,
      let list = record.id(.list).flatMap(Person.init(id:))
    else { return nil }
    id = record.id
    title = record.string(.title)
    note = record.string(.note)
    self.list = list
    assignedBy = record.assigner.flatMap(Person.init(id:))
    isPrivate = record.isPrivate
    let (written, rule) = (record.writtenTurn, record.repeats)
    let turn = rule?.current(written, at: now) ?? written
    (start, due, notifyAt) = (turn.start, turn.due, turn.notifyAt)
    (movedFrom, usual) = (turn.movedFrom, turn.usual)
    repeats = rule
    countToDo = rule?.countToDo(from: written, at: now) ?? 1
    nextTurn = rule?.nextChange(from: written, after: now)
    checklist = record.checklist(at: now)
    let address = record.string(.photo)
    photo = photos.contains(address) ? .held(address) : nil
    completedAt = record.integer(.completedAt)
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

  // The task a record holds, or nil for one that isn't deleted, that nobody can put back any more, or
  // that the phone doesn't have all of.
  init?(_ record: SyncRecord, holding photos: Set<String>, at now: Date) {
    guard record.deleted, let deletion = record.fields[.deleted]?.clock,
      Self.end(after: deletion) > now
    else { return nil }
    var kept = record
    kept.fields[.deleted] = nil
    guard let task = TaskItem(kept, holding: photos, at: now) else { return nil }
    self.task = task
    self.deletion = deletion
    deletedBy = record.deleter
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

  // Every task on it that isn't deleted, whichever group shows it. A repeating one can be here twice.
  var all: [TaskItem] { open + upcoming + completed }

  func task(_ id: UUID) -> TaskItem? { all.first { $0.id == id } }
}

extension Household {
  // A person's list as this phone holds it now, which for the other person's leaves out their private
  // tasks.
  func list(of person: Person, in db: Database) throws -> TaskList {
    let records = try RecordColumns.fetchAll(.task, where: .list, is: person.id, in: db)
    let photos = try HeldPhotos.addresses(db)
    let now = now
    return TaskList(
      records.compactMap { TaskItem($0, holding: photos, at: now) },
      deleted: records.compactMap { DeletedTask($0, holding: photos, at: now) },
      at: now,
      in: calendar
    )
  }
}
