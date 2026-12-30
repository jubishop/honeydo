import AppSync
import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync

// A task's or template's record with the others that say where it shows and what there is to check off of it:
// the project that it is in, or a project's own tasks.
struct HeldTask: Hashable, Sendable {
  var record: SyncRecord
  // The project that it shows in, or nil for one on a list by itself.
  let project: SyncRecord?
  // For a project, the tasks in it, in their order, or none for one that is gone.
  let tasks: [SyncRecord]
  // Those that were deleted by themselves, for as long as they can be put back.
  let deletedTasks: [SyncRecord]
  // For a project that is gone, those that went with it, which show nowhere until it is back. Of a hidden one, also
  // its person's own that were added meanwhile, which show on their list, until they are hidden too.
  let goneTasks: [SyncRecord]
  // Those that someone permanently deleted from a project, but for any that this phone holds, which the server kept
  // since it had heard first that someone put them back.
  private let erasedTasks: Set<UUID>

  init(_ record: SyncRecord, in project: SyncRecord? = nil) {
    self.record = record
    self.project = project
    (tasks, deletedTasks, goneTasks) = ([], [], [])
    erasedTasks = record.erasedTasks
  }

  // `named` are the tasks that name the project, and `isHeld` tells whether the phone holds one, in it or not.
  init(
    project: SyncRecord,
    of named: [SyncRecord],
    for person: Person,
    at now: Date,
    isHeld: (UUID) throws -> Bool
  ) rethrows {
    let tasks = named.filter { $0.home(in: project.undeleted, for: person) == .project }
      .sorted {
        ($0.string(.position), $0.id.uuidString) < ($1.string(.position), $1.id.uuidString)
      }
    record = project
    self.project = nil
    self.tasks = project.isDeleted ? [] : tasks.filter { !$0.isDeleted }
    let along = project.tasksDeletedAlong
    deletedTasks = tasks.filter {
      !along.contains($0.id) && DeletedTask.canRestore($0, in: project, at: now)
    }
    let isHidden = project.isDeleted && project.isPrivate
    goneTasks = tasks.filter {
      along.contains($0.id) || isHidden && !$0.isPrivate && !$0.isDeleted
    }
    erasedTasks = try project.erasedTasks.filter { try !isHeld($0) }
  }

  var id: UUID { record.id }

  // Every task that a project has or may have again.
  var allTasks: [SyncRecord] { tasks + deletedTasks + goneTasks }

  // Whose list it is on, which for a task in a project is the project's.
  var list: Person? { (project ?? record).id(.list).flatMap(Person.init(id:)) }

  // When the turn it is on took over from a missed one, in milliseconds since the Unix epoch, or else 0. A
  // missed turn makes way with no write to uncheck anything, so what was checked off before then no longer
  // counts. A task in a project goes by the project's turns.
  private func turnStart(at now: Date) -> Int {
    (project ?? record).tookOver(at: now)?.milliseconds ?? 0
  }

  // When it was completed, or nil while it is open.
  func completedAt(at now: Date) -> Int? {
    guard let time = record.integer(.completedAt) else { return nil }
    return project == nil || record.wasCompleted(in: turnStart(at: now)..<Int.max) ? time : nil
  }

  // The items of its checklist that are checked off, or nil when it has none.
  func checkedItems(at now: Date) -> Set<UUID>? {
    let checked = record.checkedItems(in: 0..<Int.max)
    guard !checked.isEmpty else { return record.items(.checklist).isEmpty ? nil : [] }
    return record.checkedItems(in: turnStart(at: now)..<Int.max)
  }

  // Its checklist in order, without an item whose text is still to come. A project has none.
  func checklist(at now: Date) -> [ChecklistItem] {
    record.isProject ? [] : record.checklist(checked: checkedItems(at: now) ?? [])
  }

  // What there is to check off, as its history keeps that.
  func items(at now: Date) -> [ItemHistory.Item] { items(checkedIn: turnStart(at: now)..<Int.max) }

  // The same with what was last checked off at one of these times, and not unchecked since. A project's task
  // that came later than them isn't there. `asWorded` leaves out what was reworded later.
  private func items(checkedIn times: Range<Int>, asWorded: Bool = false) -> [ItemHistory.Item] {
    guard record.isProject else { return record.items(checkedIn: times, asWorded: asWorded) }
    func isOlder(_ field: FieldName, of task: SyncRecord) -> Bool {
      task.fields[field].map { $0.clock.time < times.upperBound } ?? true
    }
    return
      tasks.filter { isOlder(.project, of: $0) && (!asWorded || isOlder(.title, of: $0)) }
      .map { task in
        ItemHistory.Item(
          text: task.string(.title),
          isChecked: task.wasCompleted(in: times),
          items: task.items(checkedIn: times, asWorded: asWorded),
          task: task.id
        )
      }
  }

  private var hasChecks: Bool {
    record.isProject
      ? tasks.contains { $0.integer(.completedAt) != nil || $0.hasCheckedItems }
      : record.hasCheckedItems
  }

  // What an edit wrote of what was checked off in each past turn, or nil when this build can't read it. For a
  // project, it says which task each was, which an older build left to the title, and leaves out those that
  // someone permanently deleted, which a phone that hadn't heard of that may have written since.
  var writtenHistory: ItemHistory? {
    guard var history = record.itemHistory, record.isProject else { return record.itemHistory }
    let titles = Dictionary(grouping: allTasks) { $0.string(.title) }
    history.identify(titles.compactMapValues { $0.count == 1 ? $0[0].id : nil })
    history.remove(erasedTasks)
    return history
  }

  // What was checked off in each past turn, by a time, or nil when this build can't read what the task
  // holds. A missed turn makes way with no write, so until an edit writes what was checked off for it, that
  // comes from the checks themselves.
  func itemHistory(at now: Date) -> ItemHistory? {
    guard var history = writtenHistory else { return nil }
    guard hasChecks else { return history }
    let written = Set(history.keys)
    var start = 0
    for turn in record.repeats?.missed(from: record.writtenTurn, by: now) ?? [] {
      guard let end = turn.ends?.milliseconds, end > start else { break }
      let times = start..<end
      start = end
      if written.contains(.missed(turn.day)) {
        // Some of these can have come from the other phone since it was written.
        history.check(items(checkedIn: times, asWorded: true), onMissed: turn.day)
        continue
      }
      let items = items(checkedIn: times)
      if items.contains(where: \.hasChecks) { history.add(.missed(turn.day), items) }
    }
    return history
  }
}

extension SyncRecord {
  // The record as it is once someone puts it back.
  var undeleted: SyncRecord {
    var record = self
    record.fields[.deleted] = nil
    return record
  }

  // Whether what completed it, and nothing has put back since, came at one of these times.
  fileprivate func wasCompleted(in times: Range<Int>) -> Bool {
    guard integer(.completedAt) != nil, let time = fields[.completedAt]?.clock.time else {
      return false
    }
    return times.contains(time)
  }

  fileprivate var hasCheckedItems: Bool {
    items(.checklist).values.contains { $0.bool(.done) }
  }

  // Its items that were last checked off at one of these times, and not unchecked since.
  fileprivate func checkedItems(in times: Range<Int>) -> Set<UUID> {
    let checked = items(.checklist)
      .filter { _, item in
        guard item.bool(.done), let time = item.fields[.done]?.clock.time else { return false }
        return times.contains(time)
      }
    return Set(checked.keys)
  }

  fileprivate func items(checkedIn times: Range<Int>, asWorded: Bool) -> [ItemHistory.Item] {
    let held = items(.checklist)
    return checklist(checked: checkedItems(in: times))
      .filter { item in
        guard asWorded, let text = held[item.id]?.fields[.text] else { return true }
        return text.clock.time < times.upperBound
      }
      .map { ItemHistory.Item(text: $0.text, isChecked: $0.isChecked) }
  }
}

extension Household {
  // Every task that is on a list by itself, with those of each project, and each deleted one of those too.
  func heldTasks(in db: Database) throws -> [HeldTask] { try held(.task, in: db) }

  // Every template, with the tasks of each project's, and those that have ended too. Without its project, a
  // template's task is on no list.
  func heldTemplates(in db: Database) throws -> [HeldTask] {
    try held(.template, in: db).filter { $0.project != nil || $0.record.projectID == nil }
  }

  private func held(_ type: RecordType, in db: Database) throws -> [HeldTask] {
    guard let person = try Self.person(db) else { return [] }
    let records = try RecordColumns.fetchAll(type, in: db)
    let projects = Dictionary(
      uniqueKeysWithValues: records.filter(\.isProject).map { ($0.id, $0) }
    )
    let named = Dictionary(grouping: records.filter { $0.projectID != nil }) { $0.projectID }
    let ids = Set(records.map(\.id))
    let now = now
    return records.compactMap { record in
      if record.isProject {
        return HeldTask(
          project: record,
          of: named[record.id] ?? [],
          for: person,
          at: now,
          isHeld: ids.contains
        )
      }
      let project = record.projectID.flatMap { projects[$0] }
      switch record.home(in: project, for: person) {
      case .list: return HeldTask(record)
      case .project: return record.isDeleted ? HeldTask(record, in: project) : nil
      case .nowhere: return nil
      }
    }
  }

  // The task as this phone holds it, or nil when it doesn't, or when the task shows nowhere.
  func fetchTask(_ id: UUID, in db: Database) throws -> HeldTask? {
    try fetch(.task, id, in: db)
  }

  // The same of a template, or of a task in a project's.
  func fetchTemplate(_ id: UUID, in db: Database) throws -> HeldTask? {
    guard let held = try fetch(.template, id, in: db) else { return nil }
    return held.project != nil || held.record.projectID == nil ? held : nil
  }

  // Whichever of them it is.
  func fetchEither(_ id: UUID, in db: Database) throws -> HeldTask? {
    try fetchTask(id, in: db) ?? fetchTemplate(id, in: db)
  }

  private func fetch(_ type: RecordType, _ id: UUID, in db: Database) throws -> HeldTask? {
    guard let person = try Self.person(db),
      let record = try RecordColumns.fetch(type, id: id, in: db)
    else { return nil }
    if record.isProject {
      let named = try RecordColumns.fetchAll(type, where: .project, is: id, in: db)
      return try HeldTask(project: record, of: named, for: person, at: now) {
        try RecordColumns.fetch(type, id: $0, in: db) != nil
      }
    }
    guard let projectID = record.projectID else { return HeldTask(record) }
    let project = try RecordColumns.fetch(type, id: projectID, in: db)
    switch record.home(in: project, for: person) {
    case .list: return HeldTask(record)
    case .project: return HeldTask(record, in: project)
    case .nowhere: return nil
    }
  }

  // The task or template as the phone holds it now, with its records, unless someone deleted it.
  func held(_ id: UUID, in edit: RecordEdit) throws -> (held: HeldTask, task: TaskItem) {
    let photos = try HeldPhotos.addresses(edit.db)
    guard let held = try fetchEither(id, in: edit.db),
      let task = TaskItem(held, holding: photos, at: now, in: calendar)
    else { throw Failure.missing }
    return (held, task)
  }

  // The same of a task alone, for what nobody does to a template.
  func heldTask(_ id: UUID, in edit: RecordEdit) throws -> (held: HeldTask, task: TaskItem) {
    let found = try held(id, in: edit)
    guard !found.task.isTemplate else { throw Failure.missing }
    return found
  }
}
