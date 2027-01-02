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
    var every: RemindInterval?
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

  // Whether it is a template's, and not a task's in one, so its dates are as far from `Day.that` as an entry's
  // are from the day that its wait ends.
  public private(set) var isTemplate = false
  // Whether it is a project, which holds tasks in place of a checklist. Only a new one's can change.
  public var isProject = false
  public var title = ""
  public var note = ""
  // Whose list it goes on. Another's than the task's assigns it.
  public var list: Person {
    didSet {
      guard list != oldValue, let others = otherReminders else { return }
      otherReminders = Reminders(
        whenStarts: notifyWhenStarts,
        whenDue: notifyWhenDue,
        at: notifyAt,
        every: remindEvery
      )
      (notifyWhenStarts, notifyWhenDue, notifyAt) = (others.whenStarts, others.whenDue, others.at)
      remindEvery = others.every
    }
  }
  // The project it goes into, which is on that list, or nil for the list itself. In one, a task has no
  // dates, but the form keeps those it had, for picking a list again.
  var project: UUID?
  // Whether to hide it from the other person, which a task assigned to them ignores, and so does one in a
  // project, which is private when its project is.
  public var isPrivate = false
  // Whether it goes into Someday, where a task has no dates, but the form keeps those it had here too. One in a
  // project, or a template, never does.
  var isSomeday = false
  // When each date of the task was written as the form opened, by which saving tells what came since.
  private(set) var datesWritten: [FieldName: SyncClock] = [:]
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
  // How it repeats, which needs a date unless `picked` says otherwise.
  public var repeats: RepeatRule?
  // The template that checking it off schedules, as long after as `repeats` says, or nil for the task itself.
  // One that is still to be made has the ID that it will get.
  var picked: UUID?
  // The day that the schedule gave the turn, when the date is another, and the dates that later turns go
  // on from, when they aren't the same.
  private(set) var movedFrom: Day?
  private(set) var usual: [FieldName: FieldValue] = [:]
  // Whether to notify whoever's list it is on when it starts, and when it is due.
  public var notifyWhenStarts = false
  public var notifyWhenDue = false
  // Another time to notify them, in milliseconds since the Unix epoch, which `remindEvery` begins with when
  // neither date does.
  public var notifyAt: Int? {
    didSet {
      var last = turn
      last.notifyAt = oldValue
      follow(last)
    }
  }
  // How often to remind them again after the last of those, until it is done.
  var remindEvery: RemindInterval?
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
    isTemplate = task.isTemplate && task.project == nil
    isProject = task.isProject
    title = task.title
    note = task.note
    list = task.list
    project = task.project?.id
    isPrivate = task.isPrivate
    isSomeday = task.isSomeday
    datesWritten = task.datesWritten
    start = task.start
    due = task.due
    repeats =
      task.pick.map { RepeatRule(every: $0.every, .done($0.unit), zone: $0.zone) }
      ?? task.repeats
    picked = task.pick?.template
    notifyWhenStarts = task.notifyWhenStarts && hasStartTime
    notifyWhenDue = task.notifyWhenDue && hasDueTime
    notifyAt = task.notifyAt
    // Edits on two phones can merge into one with nothing to begin from, which reminds nobody.
    if remindsOnDate || notifyAt != nil { remindEvery = task.remindEvery }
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

  // The other task that checking it off schedules, if any.
  var pick: Pick? {
    guard let picked, let repeats, case .done(let unit) = repeats.basis else { return nil }
    return Pick(template: picked, every: repeats.every, unit, zone: repeats.zone)
  }

  // What a record holds of either.
  fileprivate var scheduling: FieldValue { pick?.value ?? repeats?.value ?? .null }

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
    if isProject { draft.project = nil }
    if draft.project != nil {
      draft.isSomeday = false
      // The project says that, whatever the form's switch did while a list was picked.
      draft.isPrivate = original.isPrivate
    }
    if draft.project != nil || draft.isSomeday {
      // Each date turns off the switch that needs it.
      (draft.repeats, draft.picked) = (nil, nil)
      draft.turn = Turn()
      draft.remindEvery = nil
    } else {
      var turn = turn(over: original)
      // Once "Until it's done" is off, later turns have no first time for it either.
      if remindEvery == nil, original.remindEvery != nil, turn.usual[.notifyAt] != nil {
        turn.usual[.notifyAt] = .null
      }
      (draft.movedFrom, draft.usual) = (turn.movedFrom, turn.usual)
    }
    draft.checklist = isProject ? [] : checklist.filter { !$0.isEmpty }
    for index in draft.checklist.indices {
      draft.checklist[index].text = SyncText.trimmed(draft.checklist[index].text)
      draft.checklist[index].row = draft.checklist[index].id
    }
    return draft
  }

  var hasStartTime: Bool { start?.isTime == true }
  var hasDueTime: Bool { due?.isTime == true }
  // Whether it notifies anyone when it starts or is due.
  var remindsOnDate: Bool { notifyWhenStarts || notifyWhenDue }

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
      if draft.isProject { values[.isProject] = .bool(true) }
      if !draft.note.isEmpty { values[.note] = .string(draft.note) }
      if draft.repeats != nil { values[.repeats] = draft.scheduling }
      if let pick = draft.pick { try makeTemplate(of: pick, in: &edit) }
      if let photo = draft.photo { values[.photo] = try write(photo, in: edit) }
      if draft.notifyWhenStarts { values[.notifyWhenStarts] = .bool(true) }
      if draft.notifyWhenDue { values[.notifyWhenDue] = .bool(true) }
      if let interval = draft.remindEvery { values[.remindEvery] = interval.value }
      if let project = draft.project {
        values.merge(try self.values(putting: nil, into: project, as: draft, in: edit)) { $1 }
      } else {
        values[.list] = .id(draft.list.id)
        if draft.isSomeday { values[.someday] = .bool(true) }
        values[.position] = .string(
          try positionOnTop(
            of: draft.list,
            inSomeday: draft.isSomeday,
            startingAt: draft.start,
            in: edit
          )
        )
        if draft.list.id != edit.member {
          values.merge(assignment(as: draft, in: edit)) { $1 }
        } else if draft.isPrivate {
          values.merge(draft.list.marking(true)) { $1 }
        }
      }
      let isInTemplate = try draft.project.flatMap { try fetchTemplate($0, in: edit.db) } != nil
      let task = SyncRecord(type: isInTemplate ? .template : .task, id: UUID())
      edit.write(task, values)
      write(draft.checklist, over: [], to: task, in: &edit)
    }
  }

  private func makeTemplate(of pick: Pick, in edit: inout RecordEdit) throws {
    try makeTemplate(pick.template, in: chains(in: edit.db), by: pick.calendar, in: &edit)
  }

  // Writes what the person changed in the form, which leaves alone what another phone changed since
  // it opened with `original`.
  func save(_ draft: TaskDraft, over original: TaskDraft, to id: UUID) throws {
    let draft = try draft.checked().settled(over: original)
    try store.edit { edit in
      let (held, saved) = try held(id, in: edit)
      let record = held.record
      let isMoved = draft.list != original.list || draft.project != original.project
      var values: [FieldName: FieldValue] = [:]
      // The dates of a missed turn that made way for the next are written nowhere, so an edit that
      // bears on any of them writes them all.
      if let start = record.tookOver(at: now),
        draft.turn != original.turn || draft.scheduling != original.scheduling
          || draft.list != original.list
      {
        values = saved.turn.values
        try keepMissedTurns(of: held, by: now, in: &edit)
        uncheck(held, asOf: start, in: &edit)
      }
      if isMoved, let project = held.project {
        // What was checked off for the project's last turn doesn't count where the task goes either.
        try keepMissedTurns(of: held, by: now, in: &edit)
        if let start = project.tookOver(at: now) { uncheck(held, asOf: start, in: &edit) }
        // No phone may hold both this task and the template that tells where it came from, as once each person
        // has hidden one of them.
        countAsChanged(project, in: &edit)
      }
      if draft.scheduling != original.scheduling { values[.repeats] = draft.scheduling }
      if let pick = draft.pick, draft.picked != original.picked {
        try makeTemplate(of: pick, in: &edit)
      }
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
      // One that showed as off, for lack of anything to begin from, stays off once the task has that.
      let wasIdle =
        original.remindEvery == nil && record.remindInterval != nil
        && record.fields[.remindEvery]?.clock == original.datesWritten[.remindEvery]
      let canBegin = draft.remindsOnDate || draft.notifyAt != nil
      if draft.remindEvery != original.remindEvery || (wasIdle && canBegin) {
        values[.remindEvery] = draft.remindEvery?.value ?? .null
      }
      if isMoved, let project = draft.project {
        // Its new project can be on a later turn than what was checked off of it.
        keepChecks(of: held, in: &edit)
        values.merge(try self.values(putting: held, into: project, as: draft, in: edit)) { $1 }
      } else if isMoved {
        let start = draft.start == original.start ? saved.start : draft.start
        values[.position] = .string(
          try positionOnTop(of: draft.list, startingAt: start, in: edit)
        )
        // One that leaves a project stays on the list picked for it, though the other person moved the
        // project meanwhile.
        if held.project != nil { values[.list] = .id(draft.list.id) }
        // A task that left a project may still have its copy of the list that the project was on before.
        if draft.list != original.list || record.id(.list) != draft.list.id {
          values[.list] = .id(draft.list.id)
          values.merge(assignment(as: draft, in: edit)) { $1 }
        } else if draft.list.id == edit.member, saved.assignedBy == nil {
          values.merge(draft.list.marking(draft.isPrivate)) { $1 }
          values[.assignedBy] = .id(edit.member)
        }
        if record.isProject {
          let isPrivate = draft.list.id == edit.member && draft.isPrivate
          copy(of: held, movedTo: draft.list, isPrivate: isPrivate, in: &edit)
        }
      } else if draft.isPrivate != original.isPrivate, draft.list.id == edit.member,
        saved.list == draft.list, saved.assignedBy == nil
      {
        values.merge(record.mark(draft.isPrivate, by: draft.list)) { $1 }
        copy(of: held, movedTo: nil, isPrivate: draft.isPrivate, in: &edit)
      }
      // One that shows on a list has the dates that the form shows there, whatever it was given while it
      // named a project.
      if draft.project == nil, record.projectID != nil, isMoved || held.project == nil {
        values.merge(Self.dates(of: draft)) { $1 }
        values[.project] = .null
      }
      // What later turns go on from counts only while it is as new as the dates it stands beside, so any
      // new one takes it along.
      let isNew = Turn.dates.contains { values[$0] != nil }
      if draft.usual != original.usual || (isNew && !draft.usual.isEmpty) {
        values[.usual] = draft.turn.values[.usual]
      }
      if record.isTemplate, held.project == nil {
        let (dates, last) = (
          TemplateDates(draft.turn, in: calendar), TemplateDates(original.turn, in: calendar)
        )
        for field in Turn.dates { values[field] = dates == last ? nil : dates.values[field] }
        values[.position] = nil
      }
      if draft.isSomeday || original.isSomeday {
        values = try self.values(
          values,
          settlingSomedayOf: record,
          on: isMoved ? draft.list : saved.list,
          as: draft,
          over: original,
          in: &edit
        )
      }
      var after = record
      after.merge(values.mapValues { SyncField($0, clock: edit.clock) })
      if after.isPrivate != record.isPrivate {
        var chains = try chains(in: edit.db)
        if values[.repeats] != nil || draft.isSomeday {
          chains = chains.setting(draft.pick, of: id)
        }
        takeAlong(with: after, in: chains, in: &edit)
      }
      // What takes a task out of Someday does so for good. Otherwise assigning it later, which sets its time to
      // notify anew, could send it back.
      if !draft.isSomeday, after.bool(.someday), !record.isSomeday || !after.isSomeday {
        let clock = edit.justAfter(record, writing: [.someday])
        edit.write(record, [.someday: .bool(false)], clock: clock)
      }
      edit.write(record, values)
      // The project's history has the titles of its tasks too.
      if draft.checklist != original.checklist
        || (held.project != nil && draft.title != original.title)
      {
        try keepMissedTurns(of: held, by: now, in: &edit)
      }
      write(draft.checklist, over: original.checklist, to: record, in: &edit)
    }
  }

  // Completes a task, or puts it back where it was on its list. A repeating one moves to its next
  // turn, and is put back on the last one that was done. One that schedules another makes that one's next
  // entry, and takes it away again.
  func setCompleted(_ id: UUID, _ completed: Bool) throws {
    try store.edit { edit in
      let (held, task) = try heldTask(id, in: edit)
      if let rule = task.repeats, !task.isCompleted {
        if completed {
          let person = Person(id: edit.member)
          try checkOff(held, by: rule, at: edit.now, completer: person, in: &edit)
        } else {
          putBack(held, by: rule, in: &edit)
        }
        return
      }
      guard task.isCompleted != completed else { return }
      if held.project != nil {
        try keepMissedTurns(of: held, by: now, in: &edit)
        keepPassedTurn(of: held, by: now, in: &edit)
      }
      if completed {
        try complete(held, in: &edit)
      } else {
        try putBack(held, in: &edit)
      }
    }
  }

  // Moves an open task to just before another on its list or in its Someday, or any task to just before another
  // of its project, or to the end for nil. One that another phone gave a later start meanwhile keeps the place
  // it takes then.
  func move(_ id: UUID, before next: UUID?) throws {
    try store.edit { edit in
      let (held, moved) = try held(id, in: edit)
      if let project = held.project {
        try move(id, before: next, in: project.id, in: &edit)
        return
      }
      guard !moved.isTemplate else { throw Failure.missing }
      guard !isAhead(moved.start) else { return }
      let shown = try list(of: moved.list, in: edit.db).order(of: moved)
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

  private func move(
    _ id: UUID,
    before next: UUID?,
    in project: UUID,
    in edit: inout RecordEdit
  ) throws {
    guard let held = try fetchEither(project, in: edit.db) else { throw Failure.missing }
    let shown = held.tasks.map(\.id)
    var order = shown.filter { $0 != id }
    var place = order.endIndex
    if let next {
      guard let index = order.firstIndex(of: next) else { throw Failure.missing }
      place = index
    }
    order.insert(id, at: place)
    guard order != shown else { return }
    try keepMissedTurns(of: held, by: now, in: &edit)
    var random = SystemRandomNumberGenerator()
    let positions = held.tasks.map { ($0.id, $0.string(.position)) }
    let keys = Position.placing(
      [id],
      in: order,
      among: Dictionary(uniqueKeysWithValues: positions),
      at: edit.clock.time,
      using: &random
    )
    for (id, key) in keys { edit.write(held.record.type, id, [.position: .string(key)]) }
  }

  // What putting a task on another list writes beside its list and place, with every switch as the form
  // shows it. The person's name says that they assigned it or, on their own list, that it is theirs.
  func assignment(as draft: TaskDraft, in edit: RecordEdit) -> [FieldName: FieldValue] {
    let isOwn = draft.list.id == edit.member
    let values: [FieldName: FieldValue] = [
      .assignedBy: .id(edit.member), .markedPrivate: .bool(false),
      .notifyWhenStarts: .bool(draft.notifyWhenStarts),
      .notifyWhenDue: .bool(draft.notifyWhenDue),
      .notifyAt: draft.notifyAt.map(FieldValue.integer) ?? .null,
      .remindEvery: draft.remindEvery?.value ?? .null,
      .notifyNow: .bool(draft.notifyNow), .notifyWhenDone: .bool(draft.notifyWhenDone),
      .snoozedUntil: .null,
    ]
    return isOwn ? values.merging(draft.list.marking(draft.isPrivate)) { $1 } : values
  }

  // Every date of a task, as the form shows them.
  private static func dates(of draft: TaskDraft) -> [FieldName: FieldValue] {
    draft.turn.values.merging([
      .repeats: draft.scheduling, .snoozedUntil: .null,
      .notifyWhenStarts: .bool(draft.notifyWhenStarts),
      .notifyWhenDue: .bool(draft.notifyWhenDue),
      .remindEvery: draft.remindEvery?.value ?? .null,
    ]) { $1 }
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

  // A place on top of a person's list or its Someday. A task that is still to start takes one as if it were
  // made then, so it comes onto the list above what is there by that time.
  func positionOnTop(
    of person: Person,
    inSomeday isSomeday: Bool = false,
    startingAt start: Due? = nil,
    in edit: RecordEdit
  ) throws -> String {
    var random = SystemRandomNumberGenerator()
    let list = try list(of: person, in: edit.db)
    let top = (isSomeday ? list.someday : list.open).first?.position ?? ""
    var time = edit.clock.time
    if let start, isAhead(start) {
      time = start.date(in: calendar).milliseconds
    }
    return Position.onTop(of: top, at: time, using: &random)[0]
  }

  func isAhead(_ start: Due?) -> Bool { start?.isAhead(of: now, in: calendar) == true }
}
