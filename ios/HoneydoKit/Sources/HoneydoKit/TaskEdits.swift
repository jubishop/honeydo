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
  // When to notify whoever's list the task is on.
  private struct Reminders: Equatable {
    var whenStarts = false
    var whenDue = false
    var at: Int?
  }

  public var title = ""
  public var note = ""
  // Whose list it goes on. Another's than the task's assigns it.
  public var list: Person {
    didSet {
      guard list != oldValue, let others = otherReminders else { return }
      otherReminders = Reminders(
        whenStarts: notifyWhenStarts,
        whenDue: notifyWhenDue,
        at: notifyAt
      )
      (notifyWhenStarts, notifyWhenDue, notifyAt) = (others.whenStarts, others.whenDue, others.at)
    }
  }
  // Whether to hide it from the other person, which a task assigned to them ignores.
  public var isPrivate = false
  // `notifyWhenStarts` needs a start time, which leaves it off.
  public var start: Due? {
    didSet {
      keepDay(of: Turn(start: oldValue, due: due, movedFrom: movedFrom))
      guard !hasStartTime else { return }
      notifyWhenStarts = false
      otherReminders?.whenStarts = false
    }
  }
  // A due time turns `notifyWhenDue` on, which needs one.
  public var due: Due? {
    didSet {
      keepDay(of: Turn(start: start, due: oldValue, movedFrom: movedFrom))
      let isTime = hasDueTime
      guard isTime != (oldValue?.isTime == true) else { return }
      notifyWhenDue = isTime
      otherReminders?.whenDue = isTime
    }
  }
  // How it repeats, which needs a date.
  public var repeats: RepeatRule?
  // The day that the schedule gave the turn, when the date is another.
  private(set) var movedFrom: Day?
  // The same, or the date's own day for a turn that wasn't moved.
  var scheduledDay: Day? {
    get { movedFrom ?? repeats?.day(of: turn) }
    set { movedFrom = newValue == repeats?.day(of: turn) ? nil : newValue }
  }
  // Whether to notify whoever's list it is on when it starts, and when it is due.
  public var notifyWhenStarts = false
  public var notifyWhenDue = false
  // Another time to notify them, in milliseconds since the Unix epoch.
  public var notifyAt: Int?
  // Whether to notify them at once, and to notify the person once it is done, which only assigning
  // the task writes.
  public var notifyNow = false
  public var notifyWhenDone = false
  // For a task that the other person assigned, the reminders it has on the list it isn't on. Assigned
  // back, it starts with none.
  private var otherReminders: Reminders?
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
    start = task.start
    due = task.due
    repeats = task.repeats
    notifyWhenStarts = task.notifyWhenStarts && hasStartTime
    notifyWhenDue = task.notifyWhenDue && hasDueTime
    notifyAt = task.notifyAt
    movedFrom = task.movedFrom
    if task.assignedBy != nil { otherReminders = Reminders() }
  }

  var turn: Turn {
    get { Turn(start: start, due: due, notifyAt: notifyAt, movedFrom: movedFrom) }
    set {
      (start, due, notifyAt) = (newValue.start, newValue.due, newValue.notifyAt)
      movedFrom = newValue.movedFrom
    }
  }

  // Choosing another date moves only the turn that the task is on, which still stands for the day that
  // the schedule gave it.
  private mutating func keepDay(of last: Turn) {
    guard let repeats, repeats.days != nil else {
      movedFrom = nil
      return
    }
    scheduledDay = last.movedFrom ?? repeats.day(of: last)
  }

  // The day to save as the one that the turn was moved from. A schedule that the person set or changed
  // since `rule` begins at the date they chose, when that is one of its days.
  fileprivate func movedFrom(since rule: RepeatRule?) -> Day? {
    guard let repeats, let days = repeats.days else { return nil }
    let isChanged = days != rule?.days || repeats.every != rule?.every
    if isChanged, let day = repeats.day(of: turn), repeats.firstDay(from: day) == day { return nil }
    return movedFrom
  }

  var hasStartTime: Bool { start?.isTime == true }
  var hasDueTime: Bool { due?.isTime == true }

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
        .position: .string(try positionOnTop(of: draft.list, startingAt: draft.start, in: edit)),
      ]
      if !draft.note.isEmpty { values[.note] = .string(draft.note) }
      if let start = draft.start { values[.start] = start.value }
      if let due = draft.due { values[.due] = due.value }
      if let rule = draft.repeats { values[.repeats] = rule.value }
      if let day = draft.movedFrom(since: nil) { values[.movedFrom] = .string(day.text) }
      if let photo = draft.photo { values[.photo] = try write(photo, in: edit) }
      if draft.notifyWhenStarts { values[.notifyWhenStarts] = .bool(true) }
      if draft.notifyWhenDue { values[.notifyWhenDue] = .bool(true) }
      if let time = draft.notifyAt { values[.notifyAt] = .integer(time) }
      if draft.list.id != edit.member {
        values.merge(assignment(as: draft, in: edit)) { $1 }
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
      let (record, saved) = try held(
        id,
        in: edit,
        for: draft.list == original.list ? .correct : .manage
      )
      var values: [FieldName: FieldValue] = [:]
      // The dates of a missed turn that made way for the next are written nowhere, so an edit that
      // bears on any of them writes them all.
      if saved.turn != record.writtenTurn,
        draft.turn != original.turn || draft.repeats != original.repeats
          || draft.list != original.list
      {
        values = saved.turn.values
      }
      if draft.repeats != original.repeats { values[.repeats] = draft.repeats?.value ?? .null }
      // The day that a turn was moved from counts only while it is as new as the date, so each new date
      // takes it along.
      let movedFrom = draft.movedFrom(since: original.repeats)
      let isDated = draft.due != original.due || draft.turn.date != original.turn.date
      if movedFrom != original.movedFrom || (isDated && movedFrom != nil) {
        values[.movedFrom] = movedFrom.map { .string($0.text) } ?? .null
      }
      if draft.title != original.title { values[.title] = .string(draft.title) }
      if draft.note != original.note { values[.note] = .string(draft.note) }
      if let photo = draft.photo { values[.photo] = try write(photo, in: edit) }
      if draft.start != original.start {
        values[.start] = draft.start?.value ?? .null
        values[.snoozedUntil] = .null
        // One that waited comes onto the list now, or at its new start.
        if isAhead(saved.start) || isAhead(draft.start) {
          values[.position] = .string(
            try positionOnTop(of: saved.list, startingAt: draft.start, in: edit)
          )
        }
      }
      if draft.due != original.due {
        values[.due] = draft.due?.value ?? .null
        values[.snoozedUntil] = .null
      }
      // Without its time, a switch says nothing, and the task keeps what it last said.
      if draft.hasStartTime,
        !original.hasStartTime || draft.notifyWhenStarts != original.notifyWhenStarts
      {
        values[.notifyWhenStarts] = .bool(draft.notifyWhenStarts)
      }
      if draft.hasDueTime,
        !original.hasDueTime || draft.notifyWhenDue != original.notifyWhenDue
      {
        values[.notifyWhenDue] = .bool(draft.notifyWhenDue)
      }
      if draft.notifyAt != original.notifyAt {
        values[.notifyAt] = draft.notifyAt.map(FieldValue.integer) ?? .null
        values[.snoozedUntil] = .null
      }
      if draft.list != original.list {
        let start = draft.start == original.start ? saved.start : draft.start
        values[.position] = .string(
          try positionOnTop(of: draft.list, startingAt: start, in: edit)
        )
        values[.list] = .id(draft.list.id)
        values.merge(assignment(as: draft, in: edit)) { $1 }
      } else if draft.isPrivate != original.isPrivate {
        values[.markedPrivate] = .bool(draft.isPrivate)
      }
      if !values.isEmpty { edit.write(.task, id, values) }
    }
  }

  // Completes a task, or puts it back where it was on its list. A repeating one moves to its next
  // turn, and is put back on the last one that was done.
  func setCompleted(_ id: UUID, _ completed: Bool) throws {
    try store.edit { edit in
      let (record, task) = try held(id, in: edit, for: .manage)
      if let rule = task.repeats, !task.isCompleted {
        if completed {
          try checkOff(record, by: rule, at: edit.now, in: &edit)
        } else {
          putBack(record, in: &edit)
        }
        return
      }
      guard task.isCompleted != completed else { return }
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

  // Moves an open task to just before another on its list, or to the end for nil. One that another
  // phone gave a later start meanwhile keeps the place it takes then.
  func move(_ id: UUID, before next: UUID?) throws {
    try store.edit { edit in
      let moved = try task(id, in: edit, for: .manage)
      guard !isAhead(moved.start) else { return }
      let shown = try list(of: moved.list, in: edit.db).open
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
      let tasks = try list(of: person, in: edit.db).open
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
    try held(id, in: edit, for: access).task
  }

  // The same, with its record.
  func held(
    _ id: UUID,
    in edit: RecordEdit,
    for access: TaskItem.Access
  ) throws -> (record: SyncRecord, task: TaskItem) {
    let photos = try HeldPhotos.addresses(edit.db)
    guard let record = try edit.fetch(.task, id),
      let task = TaskItem(record, holding: photos, at: now)
    else { throw Failure.missing }
    let own = Person(id: edit.member).map(task.access(for:))
    guard own == .manage || own == access else { throw Failure.notAllowed }
    return (record, task)
  }

  // What assigning a task writes beside its list and place, with every switch as the form shows it.
  private func assignment(as draft: TaskDraft, in edit: RecordEdit) -> [FieldName: FieldValue] {
    [
      .assignedBy: .id(edit.member), .markedPrivate: .bool(false),
      .notifyWhenStarts: .bool(draft.notifyWhenStarts),
      .notifyWhenDue: .bool(draft.notifyWhenDue),
      .notifyAt: draft.notifyAt.map(FieldValue.integer) ?? .null,
      .notifyNow: .bool(draft.notifyNow), .notifyWhenDone: .bool(draft.notifyWhenDone),
      .snoozedUntil: .null,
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

  // A place on top of a person's list, which a task that is still to start takes as if it were made
  // then, so it comes onto the list above what is there by that time.
  func positionOnTop(
    of person: Person,
    startingAt start: Due?,
    in edit: RecordEdit
  ) throws -> String {
    var random = SystemRandomNumberGenerator()
    let top = try list(of: person, in: edit.db).open.first?.position ?? ""
    var time = edit.clock.time
    if let start, isAhead(start) {
      time = start.date(in: calendar).milliseconds
    }
    return Position.onTop(of: top, at: time, using: &random)[0]
  }

  func isAhead(_ start: Due?) -> Bool { start?.isAhead(of: now, in: calendar) == true }
}
