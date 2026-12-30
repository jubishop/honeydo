import AppSync
import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync

// Where a task shows.
enum Home {
  case list
  case project
  // Its project went, or is hidden, and the task with it.
  case nowhere
}

extension SyncRecord {
  // Where this person's phone shows a task, by the project that it names, if the phone holds that. It
  // follows from the two records alone, so both people's phones agree.
  func home(in project: SyncRecord?, for person: Person) -> Home {
    guard projectID != nil else { return .list }
    guard let project, project.isProject, project.fields[.title] != nil,
      project.fields[.list] != nil
    else {
      // The other person's own goes into the project that they hid, once their phone hears of it.
      return assigner != nil || id(.list) == person.id ? .list : .nowhere
    }
    // A visible one of the same person's is hidden with it. Any other stays out of a hidden project, even one that
    // it was deleted along with, since the other person's phone hears of neither.
    let isOwn = assigner == nil && id(.list) == project.id(.list)
    if project.isPrivate, !isPrivate, !isOwn { return .list }
    if project.isDeleted { return project.tasksDeletedAlong.contains(id) ? .nowhere : .list }
    // One that its person hid, as while the other put it into a project that both see, stays hidden, and so out.
    return isPrivate && !project.isPrivate ? .list : .project
  }
}

extension RecordEdit {
  // Writes fields of a task or template, without those that its type doesn't have.
  mutating func write(
    _ record: SyncRecord,
    _ values: [FieldName: FieldValue],
    clock: SyncClock? = nil
  ) {
    let values = values.filter { record.type.rule($0.key) != nil }
    if !values.isEmpty { write(record.type, record.id, values, clock: clock) }
  }

  // The clock of a write that no person asked for: only just later than what it replaces in these fields, so
  // it loses to whatever someone did since that this phone hasn't heard of.
  func justAfter(_ record: SyncRecord, writing fields: some Sequence<FieldName>) -> SyncClock {
    let last = fields.compactMap { record.fields[$0]?.clock }.max() ?? zero
    return SyncClock(time: last.time, counter: last.counter + 1, phone: phone)
  }
}

// What a task in a project has of it: a copy of whose list it is on and whether it is private, since the
// server decides who may see a task from that task alone.
extension Household {
  // What putting a task into a project writes. Its dates go, and it comes last. `held` is the task, or nil
  // for a new one.
  func values(
    putting held: HeldTask?,
    into id: UUID,
    as draft: TaskDraft,
    in edit: RecordEdit
  ) throws -> [FieldName: FieldValue] {
    guard let project = try fetchEither(id, in: edit.db), project.record.isProject,
      !project.record.isDeleted, project.record.integer(.completedAt) == nil,
      let list = project.list
    else { throw Failure.missingProject }
    guard project.allTasks.count < SyncLimits.projectTasks else { throw Failure.fullProject }
    var random = SystemRandomNumberGenerator()
    let last = project.tasks.last?.string(.position) ?? ""
    var values: [FieldName: FieldValue] = [
      .project: .id(id),
      .position: .string(Position.onTop(of: last, at: edit.clock.time, using: &random)[0]),
    ]
    for field in Turn.dates + [.movedFrom, .usual, .repeats, .snoozedUntil]
    where held.map({ $0.record.value(field) != .null }) ?? false {
      values[field] = .null
    }
    // It is no entry there, and may come to show to someone who can't see its template. The task that a template
    // was made from names none.
    if let record = held?.record,
      try record.id(.template) != nil || fetchTemplate(record.templateID, in: edit.db) != nil
    {
      values[.template] = .null
    }
    let isPrivate = project.record.isPrivate
    if held?.record.id(.list) != list.id {
      values[.list] = .id(list.id)
      if held != nil || list.id != edit.member {
        var draft = draft
        (draft.list, draft.isPrivate) = (list, isPrivate)
        values.merge(assignment(as: draft, in: edit)) { $1 }
      } else if isPrivate {
        values.merge(list.marking(true)) { $1 }
      }
    } else if let held, list.id == edit.member {
      if held.record.assigner == nil {
        // At once, so one that goes into a private project leaves the other person's phone with nothing. One
        // that both people see all along gets no mark, which would undo a hiding that this phone hasn't
        // heard of.
        if isPrivate || held.record.isPrivate {
          values.merge(held.record.mark(isPrivate, by: list)) { $1 }
        }
        // With its list, so it goes there though the other person, whose phone was offline too, moved it or
        // its last project to theirs before.
        if isPrivate { values[.list] = .id(list.id) }
      } else if isPrivate {
        throw Failure.missingProject
      }
    }
    return values
  }

  // Gives the tasks of a project that someone moved, hid, or showed their copies of that, those deleted
  // included. `list` is whose it goes to, or nil when it stays.
  func copy(
    of project: HeldTask,
    movedTo list: Person?,
    isPrivate: Bool,
    in edit: inout RecordEdit
  ) {
    for task in project.allTasks {
      if let list {
        edit.write(task, Self.copy(on: list, by: edit.member, isPrivate: isPrivate))
      } else if task.assigner == nil, let person = project.list {
        edit.write(task, task.mark(isPrivate, by: person))
      }
    }
  }

  // What moving a project writes on each of its tasks. The project alone notifies anyone of that.
  private static func copy(
    on list: Person,
    by mover: UUID,
    isPrivate: Bool
  ) -> [FieldName: FieldValue] {
    let values: [FieldName: FieldValue] = [
      .list: .id(list.id), .assignedBy: .id(mover), .markedPrivate: .bool(false),
      .notifyNow: .bool(false), .notifyWhenDone: .bool(false),
    ]
    return list.id == mover ? values.merging(list.marking(isPrivate)) { $1 } : values
  }

  // The projects with tasks whose copies differ, as when one person adds a task while the other moves the
  // project, and the entries, projects or not, that are back though `deleted` still says that they are gone.
  func unsettledProjects(in db: Database) throws -> [UUID] {
    let ids = try String.fetchAll(
      db,
      sql: """
        SELECT project FROM task WHERE project IS NOT NULL
        UNION SELECT project FROM template WHERE project IS NOT NULL
        UNION SELECT id FROM task
          WHERE deleted = 1 AND (takenBack = 1 OR skipped = 1 AND completedAt IS NOT NULL)
        ORDER BY project
        """
    )
    return try ids.compactMap(UUID.init(uuidString:))
      .filter { id in
        guard let project = try fetchEither(id, in: db) else { return false }
        return try project.allTasks.contains { $0.differs(from: project.record) }
          || revived(project.record, in: db) != nil
      }
  }

  // An entry that was skipped though someone had done it, or taken back though someone had changed it, or a task
  // of it, since a template made it, as it is once it is back, or nil for any other.
  private func revived(_ entry: SyncRecord, in db: Database) throws -> HeldTask? {
    guard entry.deleted, !entry.isDeleted || entry.isTakenBack, let person = try Self.person(db)
    else { return nil }
    guard entry.isProject else { return entry.isDeleted ? nil : HeldTask(entry.undeleted) }
    let named = try RecordColumns.fetchAll(entry.type, where: .project, is: entry.id, in: db)
    let held = HeldTask(project: entry.undeleted, of: named, for: person, at: now)
    return try entry.isDeleted && isAsMade(held, in: db) ? nil : held
  }

  // Gives those tasks the copies that their projects have, and has `deleted` say that those entries are back. A
  // project's own record doesn't tell of a change to its tasks, and an older build and what fetches photos go
  // by `deleted` alone. No person asked for that, so each write is only just later than the one that it
  // replaces. It loses to any that someone made since and this phone hasn't heard of, such as when they hid the
  // project.
  func settleProjects() throws {
    try store.edit(byPerson: false) { edit in
      for id in try unsettledProjects(in: edit.db) {
        guard var project = try fetchEither(id, in: edit.db), let list = project.list else {
          continue
        }
        if let revived = try revived(project.record, in: edit.db) {
          let clock = edit.justAfter(project.record, writing: [.deleted])
          edit.write(project.record, [.deleted: .bool(false)], clock: clock)
          project = revived
        }
        let isPrivate = project.record.isPrivate
        let mover = project.record.assigner ?? list.id
        for task in project.allTasks where task.differs(from: project.record) {
          let values =
            task.id(.list) == list.id
            ? task.mark(isPrivate, by: list)
            : Self.copy(on: list, by: mover, isPrivate: isPrivate)
          edit.write(task, values, clock: edit.justAfter(task, writing: values.keys))
        }
      }
    }
  }
}

extension SyncRecord {
  // What marks a person's own task on their list as private, or not. A build from before each person had a
  // mark of their own looks for their name beside `private` once the task has any in `assignedBy`. One
  // without gets no name, which would undo the mark that such a build on another phone of theirs, knowing of
  // none, makes meanwhile.
  func mark(_ isPrivate: Bool, by person: Person) -> [FieldName: FieldValue] {
    var values = person.marking(isPrivate)
    if fields[.assignedBy] != nil { values[.assignedBy] = .id(person.id) }
    return values
  }

  fileprivate func differs(from project: SyncRecord) -> Bool {
    id(.list) != project.id(.list) || isPrivate != project.isPrivate
  }
}
