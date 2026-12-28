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

  // An item of the checklist.
  public struct Item: Identifiable, Equatable, Sendable {
    public let id: UUID
    // The form's row that shows it. Return passes it on to the next item, and a drag can replace it.
    public internal(set) var row: UUID
    public var text: String
    // Whether it was checked off before it was saved. One that is saved already is checked off at once,
    // whatever becomes of the form.
    var isChecked = false

    init(id: UUID = UUID(), text: String = "") {
      self.id = id
      row = id
      self.text = text
    }

    var isEmpty: Bool { SyncText.trimmed(text).isEmpty }
    var isTooLong: Bool { SyncText.trimmed(text).count > SyncLimits.item.upperBound }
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
      var last = turn
      last.start = oldValue
      follow(last)
      guard !hasStartTime else { return }
      notifyWhenStarts = false
      otherReminders?.whenStarts = false
    }
  }
  // A due time turns `notifyWhenDue` on, which needs one.
  public var due: Due? {
    didSet {
      var last = turn
      last.due = oldValue
      follow(last)
      let isTime = hasDueTime
      guard isTime != (oldValue?.isTime == true) else { return }
      notifyWhenDue = isTime
      otherReminders?.whenDue = isTime
    }
  }
  // How it repeats, which needs a date.
  public var repeats: RepeatRule?
  // The day that the schedule gave the turn, when the date is another, and the dates that later turns go
  // on from, when they aren't the same.
  private(set) var movedFrom: Day?
  private(set) var usual: [FieldName: FieldValue] = [:]
  // Whether to notify whoever's list it is on when it starts, and when it is due.
  public var notifyWhenStarts = false
  public var notifyWhenDue = false
  // Another time to notify them, in milliseconds since the Unix epoch.
  public var notifyAt: Int? {
    didSet {
      var last = turn
      last.notifyAt = oldValue
      follow(last)
    }
  }
  // Whether to notify them at once, and to notify the person once it is done, which only assigning
  // the task writes.
  public var notifyNow = false
  public var notifyWhenDone = false
  // For a task that the other person assigned to this one, the reminders it has on the list it isn't on.
  // Assigned back, it starts with none.
  private var otherReminders: Reminders?
  // An empty one isn't saved.
  var checklist: [Item] = []
  // Nil leaves the task's photo as it is, whatever another phone made of it since the form opened.
  public var photo: PhotoEdit?

  init(list: Person) {
    self.list = list
  }

  // What the form holds as this person opens a task in it.
  init(_ task: TaskItem, for person: Person) {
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
    (movedFrom, usual) = (task.movedFrom, task.usual)
    checklist = task.checklist.map { Item(id: $0.id, text: $0.text) }
    if task.list == person, task.assignedBy != nil { otherReminders = Reminders() }
  }

  var turn: Turn {
    get { Turn(start: start, due: due, notifyAt: notifyAt, movedFrom: movedFrom, usual: usual) }
    set {
      (start, due, notifyAt) = (newValue.start, newValue.due, newValue.notifyAt)
      (movedFrom, usual) = (newValue.movedFrom, newValue.usual)
    }
  }

  // Works out what a change to one of its dates does to later turns.
  private mutating func follow(_ last: Turn) {
    let turn = repeats?.changed(last, to: turn)
    (movedFrom, usual) = (turn?.movedFrom, turn?.usual ?? [:])
  }

  // The turn that saving makes of the one the form opened with. All that changed is one edit, whichever
  // the person changed first.
  func turn(over original: TaskDraft) -> Turn {
    guard let repeats, repeats.days != nil else {
      return Turn(start: start, due: due, notifyAt: notifyAt)
    }
    // A schedule that the person set or changed begins with the turn as it was worked out at each change.
    guard repeats.days == original.repeats?.days, repeats.every == original.repeats?.every else {
      return repeats.beginning(with: turn)
    }
    guard list != original.list else { return repeats.changed(original.turn, to: turn) }
    // Moving a task to the other list sets its other time to notify anew, even along with the date.
    var moved = turn
    moved.notifyAt = original.notifyAt
    return repeats.changed(repeats.changed(original.turn, to: moved), to: turn)
  }

  // The same, with what else the form holds that saving would write.
  func settled(over original: TaskDraft) -> TaskDraft {
    var draft = self
    let turn = turn(over: original)
    (draft.movedFrom, draft.usual) = (turn.movedFrom, turn.usual)
    draft.checklist = checklist.filter { !$0.isEmpty }
    for index in draft.checklist.indices {
      draft.checklist[index].text = SyncText.trimmed(draft.checklist[index].text)
      draft.checklist[index].row = draft.checklist[index].id
    }
    return draft
  }

  var hasStartTime: Bool { start?.isTime == true }
  var hasDueTime: Bool { due?.isTime == true }

  var hasValidTitle: Bool { SyncLimits.title.contains(SyncText.trimmed(title).count) }
  var hasValidNote: Bool { SyncText.trimmed(note).count <= SyncLimits.note }
  var hasValidItems: Bool { !checklist.contains(where: \.isTooLong) }

  // Without the spaces around its text.
  fileprivate func checked() throws -> TaskDraft {
    guard hasValidTitle else { throw Household.Failure.invalidTitle }
    guard hasValidNote else { throw Household.Failure.invalidNote }
    guard hasValidItems else { throw Household.Failure.invalidItem }
    var draft = self
    draft.title = SyncText.trimmed(title)
    draft.note = SyncText.trimmed(note)
    return draft
  }
}

// The actions the app offers on tasks. Either person may take each on any task their phone holds.
extension Household {
  // Adds a task to the person's own list, or assigns one to the other person.
  func add(_ draft: TaskDraft) throws {
    let draft = try draft.checked().settled(over: TaskDraft(list: draft.list))
    try store.edit { edit in
      var values = draft.turn.values.filter { $0.value != .null }
      values[.title] = .string(draft.title)
      values[.list] = .id(draft.list.id)
      values[.position] = .string(
        try positionOnTop(of: draft.list, startingAt: draft.start, in: edit)
      )
      if !draft.note.isEmpty { values[.note] = .string(draft.note) }
      if let rule = draft.repeats { values[.repeats] = rule.value }
      if let photo = draft.photo { values[.photo] = try write(photo, in: edit) }
      if draft.notifyWhenStarts { values[.notifyWhenStarts] = .bool(true) }
      if draft.notifyWhenDue { values[.notifyWhenDue] = .bool(true) }
      if draft.list.id != edit.member {
        values.merge(assignment(as: draft, in: edit)) { $1 }
      } else if draft.isPrivate {
        values[.markedPrivate] = .bool(true)
      }
      let task = SyncRecord(type: .task, id: UUID())
      edit.write(.task, task.id, values)
      write(draft.checklist, over: [], to: task, in: &edit)
    }
  }

  // Writes what the person changed in the form, which leaves alone what another phone changed since
  // it opened with `original`.
  func save(_ draft: TaskDraft, over original: TaskDraft, to id: UUID) throws {
    let draft = try draft.checked().settled(over: original)
    try store.edit { edit in
      let (record, saved) = try held(id, in: edit)
      var values: [FieldName: FieldValue] = [:]
      // The dates of a missed turn that made way for the next are written nowhere, so an edit that
      // bears on any of them writes them all.
      if let start = record.tookOver(at: now),
        draft.turn != original.turn || draft.repeats != original.repeats
          || draft.list != original.list
      {
        values = saved.turn.values
        keepMissedTurns(of: record, by: now, in: &edit)
        uncheck(record, asOf: start, in: &edit)
      }
      if draft.repeats != original.repeats { values[.repeats] = draft.repeats?.value ?? .null }
      // The day that a turn was moved from counts only while it is as new as the date, so each new date
      // takes it along.
      let isDated = draft.due != original.due || draft.turn.date != original.turn.date
      if draft.movedFrom != original.movedFrom || (isDated && draft.movedFrom != nil) {
        values[.movedFrom] = draft.turn.values[.movedFrom]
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
      } else if draft.isPrivate != original.isPrivate, draft.list.id == edit.member,
        saved.list == draft.list
      {
        values[.markedPrivate] = .bool(draft.isPrivate)
        // The mark on one that the person moved to their list counts only along with their name.
        if record.fields[.assignedBy] != nil, saved.assignedBy == nil {
          values[.assignedBy] = .id(edit.member)
        }
      }
      // What later turns go on from counts only while it is as new as the dates it stands beside, so any
      // new one takes it along.
      let isNew = Turn.dates.contains { values[$0] != nil }
      if draft.usual != original.usual || (isNew && !draft.usual.isEmpty) {
        values[.usual] = draft.turn.values[.usual]
      }
      if !values.isEmpty { edit.write(.task, id, values) }
      if draft.checklist != original.checklist { keepMissedTurns(of: record, by: now, in: &edit) }
      write(draft.checklist, over: original.checklist, to: record, in: &edit)
    }
  }

  // Completes a task, or puts it back where it was on its list. A repeating one moves to its next
  // turn, and is put back on the last one that was done.
  func setCompleted(_ id: UUID, _ completed: Bool) throws {
    try store.edit { edit in
      let (record, task) = try held(id, in: edit)
      if let rule = task.repeats, !task.isCompleted {
        if completed {
          let person = Person(id: edit.member)
          try checkOff(record, by: rule, at: edit.now, completer: person, in: &edit)
        } else {
          putBack(record, by: rule, in: &edit)
        }
        return
      }
      guard task.isCompleted != completed else { return }
      edit.write(.task, id, completed ? Self.completion(in: edit) : [.completedAt: .null])
    }
  }

  // What completing an ordinary task writes.
  static func completion(in edit: RecordEdit) -> [FieldName: FieldValue] {
    [.completedAt: .integer(edit.now), .completedBy: .id(edit.member)]
  }

  // Deletes a task, which either person can then put back for a while.
  func delete(_ id: UUID) throws {
    try store.edit { edit in
      _ = try held(id, in: edit)
      edit.write(.task, id, [.deleted: .bool(true), .deletedBy: .id(edit.member)])
    }
  }

  // Puts a deleted task back where it was, with everything it held. One that the other person has put
  // back by now stays as it is.
  func restore(_ id: UUID) throws {
    try store.edit { edit in
      guard let record = try edit.fetch(.task, id) else { throw Failure.missing }
      guard record.deleted else { return }
      guard DeletedTask(record, holding: [], at: now) != nil else { throw Failure.missing }
      edit.write(.task, id, [.deleted: .bool(false)])
    }
  }

  // Moves an open task to just before another on its list, or to the end for nil. One that another
  // phone gave a later start meanwhile keeps the place it takes then.
  func move(_ id: UUID, before next: UUID?) throws {
    try store.edit { edit in
      let moved = try held(id, in: edit).task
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

  // Puts the open tasks with due dates on top of a person's list, the soonest first. Those due
  // together keep their order, as do the rest.
  func sortByDue(_ person: Person) throws {
    try store.edit { edit in
      let tasks = try list(of: person, in: edit.db).open
      let sorted =
        tasks.compactMap { task in task.due.map { (task: task, due: $0) } }
        .sorted { $0.due.isSooner(than: $1.due, in: calendar) }
        .map(\.task)
      guard !tasks.starts(with: sorted) else { return }
      write(sorted, onTopOf: tasks, in: &edit)
    }
  }

  // The task as the phone holds it now, with its record.
  func held(_ id: UUID, in edit: RecordEdit) throws -> (record: SyncRecord, task: TaskItem) {
    let photos = try HeldPhotos.addresses(edit.db)
    guard let record = try edit.fetch(.task, id),
      let task = TaskItem(record, holding: photos, at: now)
    else { throw Failure.missing }
    return (record, task)
  }

  // What putting a task on another list writes beside its list and place, with every switch as the form
  // shows it. The person's name says that they assigned it or, on their own list, that it is theirs.
  private func assignment(as draft: TaskDraft, in edit: RecordEdit) -> [FieldName: FieldValue] {
    [
      .assignedBy: .id(edit.member),
      .markedPrivate: .bool(draft.list.id == edit.member && draft.isPrivate),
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
