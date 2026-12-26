import AppSync
import AppSyncPhone
import Foundation
import HoneydoSync

// What the person does to a task's photo.
public enum PhotoEdit: Equatable, Sendable {
  case set(PreparedPhoto)
  case remove
}

// What the task form holds.
public struct TaskDraft: Equatable, Sendable {
  public var title = ""
  public var note = ""
  // Whose list it goes on. Another's than the task's assigns it.
  public var list: Person
  // Whether to hide it from the other person, which a task assigned to them ignores.
  public var isPrivate = false
  public var due: Due?
  // Nil leaves the task's photo as it is, whatever another phone made of it since the form opened.
  public var photo: PhotoEdit?

  init(list: Person) {
    self.list = list
  }

  init(_ task: TaskItem) {
    title = task.title
    note = task.note
    list = task.list
    isPrivate = task.isPrivate
    due = task.due
  }

  var hasValidTitle: Bool { SyncLimits.title.contains(SyncText.trimmed(title).count) }
  var hasValidNote: Bool { SyncText.trimmed(note).count <= SyncLimits.note }

  // Without the spaces around its text.
  fileprivate func checked() throws -> TaskDraft {
    guard hasValidTitle else { throw Household.Failure.invalidTitle }
    guard hasValidNote else { throw Household.Failure.invalidNote }
    var draft = self
    draft.title = SyncText.trimmed(title)
    draft.note = SyncText.trimmed(note)
    return draft
  }
}

// The actions the app offers on tasks. Each checks that the person may take it, since the server
// takes any edit from either phone.
extension Household {
  // Adds a task to the person's own list, or assigns one to the other person.
  func add(_ draft: TaskDraft) throws {
    let draft = try draft.checked()
    try store.edit { edit in
      var values: [FieldName: FieldValue] = [
        .title: .string(draft.title), .list: .id(draft.list.id),
        .position: .string(try positionOnTop(of: draft.list, in: edit)),
      ]
      if !draft.note.isEmpty { values[.note] = .string(draft.note) }
      if let due = draft.due { values[.due] = due.value }
      if let photo = draft.photo { values[.photo] = try write(photo, in: edit) }
      if draft.due?.isTime == true { values[.notifyWhenDue] = .bool(true) }
      if draft.list.id != edit.member {
        values.merge(assignment(of: nil, notifyWhenDue: draft.due?.isTime == true, in: edit)) { $1 }
      } else if draft.isPrivate {
        values[.markedPrivate] = .bool(true)
      }
      edit.write(.task, UUID(), values)
    }
  }

  // Writes what the person changed in the form, which leaves alone what another phone changed since
  // it opened with `original`.
  func save(_ draft: TaskDraft, over original: TaskDraft, to id: UUID) throws {
    let draft = try draft.checked()
    try store.edit { edit in
      let task = try task(id, in: edit, for: draft.list == original.list ? .correct : .manage)
      var values: [FieldName: FieldValue] = [:]
      if draft.title != original.title { values[.title] = .string(draft.title) }
      if draft.note != original.note { values[.note] = .string(draft.note) }
      if let photo = draft.photo { values[.photo] = try write(photo, in: edit) }
      let givenTime = draft.due?.isTime == true && original.due?.isTime != true
      if draft.due != original.due {
        values[.due] = draft.due?.value ?? .null
        values[.snoozedUntil] = .null
        if givenTime { values[.notifyWhenDue] = .bool(true) }
      }
      if draft.list != original.list {
        values[.position] = .string(try positionOnTop(of: draft.list, in: edit))
        values[.list] = .id(draft.list.id)
        values.merge(assignment(of: task, notifyWhenDue: givenTime, in: edit)) { $1 }
      } else if draft.isPrivate != original.isPrivate {
        values[.markedPrivate] = .bool(draft.isPrivate)
      }
      if !values.isEmpty { edit.write(.task, id, values) }
    }
  }

  // Completes a task, or puts it back where it was on its list.
  func setCompleted(_ id: UUID, _ completed: Bool) throws {
    try store.edit { edit in
      guard try task(id, in: edit, for: .manage).isCompleted != completed else { return }
      edit.write(.task, id, [.completedAt: completed ? .integer(edit.now) : .null])
    }
  }

  // Deletes a task, or withdraws one that the person assigned, for good.
  func delete(_ id: UUID) throws {
    try store.edit { edit in
      _ = try task(id, in: edit, for: .correct)
      edit.write(.task, id, [.deleted: .bool(true)])
    }
  }

  // Moves an open task to just before another on its list, or to the end for nil.
  func move(_ id: UUID, before next: UUID?) throws {
    try store.edit { edit in
      let moved = try task(id, in: edit, for: .manage)
      let shown = try TaskList.fetch(of: moved.list, in: edit.db).open
      var tasks = shown.filter { $0.id != id }
      var place = tasks.endIndex
      if let next {
        guard let index = tasks.firstIndex(where: { $0.id == next }) else { throw Failure.missing }
        place = index
      }
      tasks.insert(moved, at: place)
      guard tasks != shown else { return }
      if place == 0 {
        write([moved], onTopOf: tasks, in: &edit)
        return
      }
      let below = tasks.indices ~= place + 1 ? tasks[place + 1].position : ""
      var random = SystemRandomNumberGenerator()
      if let key = Position.between(below, tasks[place - 1].position, using: &random) {
        edit.write(.task, id, [.position: .string(key)])
      } else {
        write(tasks, onTopOf: tasks, in: &edit)
      }
    }
  }

  // Puts the open tasks with due dates on top of the person's list, the soonest first. Those due
  // together keep their order, as do the rest.
  func sortByDue() throws {
    try store.edit { edit in
      guard let person = Person(id: edit.member) else { return }
      let tasks = try TaskList.fetch(of: person, in: edit.db).open
      let sorted =
        tasks.compactMap { task in task.due.map { (task: task, due: $0) } }
        .sorted { $0.due.isSooner(than: $1.due, in: calendar) }
        .map(\.task)
      guard !tasks.starts(with: sorted) else { return }
      write(sorted, onTopOf: tasks, in: &edit)
    }
  }

  // The task as the phone holds it now, which the person may at least correct or manage.
  private func task(
    _ id: UUID,
    in edit: RecordEdit,
    for access: TaskItem.Access
  ) throws -> TaskItem {
    let photos = try HeldPhotos.addresses(edit.db)
    guard let record = try edit.fetch(.task, id), let task = TaskItem(record, holding: photos)
    else { throw Failure.missing }
    let own = Person(id: edit.member).map(task.access(for:))
    guard own == .manage || own == access else { throw Failure.notAllowed }
    return task
  }

  // What assigning a task, or a new one for nil, writes beside its list and place. A task of the
  // person's own keeps when it notifies, and one assigned back starts with that off, unless this edit
  // turns it on.
  private func assignment(
    of task: TaskItem?,
    notifyWhenDue: Bool,
    in edit: RecordEdit
  ) -> [FieldName: FieldValue] {
    let kept = task?.assignedBy == nil ? task : nil
    return [
      .assignedBy: .id(edit.member), .markedPrivate: .bool(false),
      .notifyWhenDue: .bool(notifyWhenDue || kept?.notifyWhenDue == true),
      .notifyAt: (kept?.notifyAt).map(FieldValue.integer) ?? .null,
      .notifyNow: .bool(false), .notifyWhenDone: .bool(false), .snoozedUntil: .null,
    ]
  }

  // Keeps a new photo on this phone, to upload, and returns what the task's field becomes.
  private func write(_ photo: PhotoEdit, in edit: RecordEdit) throws -> FieldValue {
    switch photo {
    case .set(let photo):
      try HeldPhotos.keep(photo.jpeg, address: photo.address, in: edit.db)
      return .string(photo.address)
    case .remove: return .null
    }
  }

  // Gives tasks new places on top of a list, in the order given.
  private func write(_ tasks: [TaskItem], onTopOf list: [TaskItem], in edit: inout RecordEdit) {
    var random = SystemRandomNumberGenerator()
    let top = list.map(\.position).max() ?? ""
    let keys = Position.onTop(tasks.count, of: top, at: edit.clock.time, using: &random)
    for (task, key) in zip(tasks, keys) {
      edit.write(.task, task.id, [.position: .string(key)])
    }
  }

  private func positionOnTop(of person: Person, in edit: RecordEdit) throws -> String {
    var random = SystemRandomNumberGenerator()
    let top = try TaskList.fetch(of: person, in: edit.db).open.first?.position ?? ""
    return Position.onTop(of: top, at: edit.clock.time, using: &random)[0]
  }
}
