import AppSync
import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync

// Making a template from a task, and an entry from a template. Each is a whole copy of what the other is at that
// moment, with nothing checked off, and shares nothing with it from then on.
extension Household {
  // Makes the template of a task, unless it has one that lasts. One that has ended is made anew.
  func makeTemplate(_ id: UUID, in chains: Chains, by calendar: Calendar, in edit: inout RecordEdit)
    throws
  {
    guard !chains.lasting(at: now, in: self.calendar).contains(id) else { return }
    guard let original = chains.original(of: id) else { throw Failure.missing }
    let isNew = try edit.fetch(.template, id) == nil
    try copy(
      original,
      to: SyncRecord(type: .template, id: id),
      with: chains.templateValues(for: original, at: now, in: calendar),
      clock: isNew ? .making(at: edit.now, on: edit.phone) : nil,
      in: &edit
    )
  }

  // Makes the entry that checking off or skipping another calls for, as of when someone did that. The wait for
  // it begins on `day`, or without one, on the day of that time. Another phone may have made it already, or yet
  // make it, from the same template, so nothing here replaces what a person did to it. A pick that doesn't count,
  // as when this phone lacks the template, makes nothing. Two phones that each put the task back can leave its
  // count at one whose entry is there already, so the count goes on past each that this one can't be. Returns the
  // count that it made the entry by, or nil for none.
  @discardableResult
  func makeNext(
    after record: SyncRecord,
    waitingFrom day: Day? = nil,
    at time: Int,
    in edit: inout RecordEdit
  ) throws -> Int? {
    guard let pick = record.pick, let template = try fetchTemplate(pick.template, in: edit.db),
      let list = template.list, template.record.fields[.title] != nil,
      template.record.isPrivate == record.isPrivate
    else { return nil }
    var record = record
    // A task that is to do was put back since it made any entry, so that is the next one only while it is still
    // to do and of this template. One that was done or skipped may have made it by the same check-off on another
    // phone, so whoever ended it since did so for good.
    let isToDo = record.isToDo
    // One that was skipped already stays so only while no count is later, as putting it back writes.
    let clock = record.isSkipped ? edit.justAfter(record, writing: [.timesPutBack]) : edit.clock
    while try isSpent(record, isToDo: isToDo, on: template, in: edit) {
      let timesPutBack = FieldValue.integer(record.timesPutBack + 1)
      edit.write(.task, record.id, [.timesPutBack: timesPutBack], clock: clock)
      record.fields[.timesPutBack] = SyncField(timesPutBack, clock: clock)
    }
    let day = day ?? Day(Date(milliseconds: time), in: pick.calendar)
    let turn = template.record.templateDates.turn(on: pick.day(after: day), in: pick.calendar)
    var values = turn.values.filter { Turn.dates.contains($0.key) }
    values[.template] = .id(template.id)
    values[.repeats] = template.record.pick?.value ?? .null
    values[.position] = .string(try positionOnTop(of: list, startingAt: turn.start, in: edit))
    try copy(
      template,
      to: SyncRecord(type: .task, id: record.nextEntryID),
      with: values,
      clock: .making(at: time, on: edit.phone),
      in: &edit
    )
    edit.write(.task, record.id, [.scheduled: .integer(record.timesPutBack)])
    if record.timesPutBack > 0 {
      // The one before this comes back if the task turns out to be gone for good.
      try KeptNext(task: record.id, timesPutBack: record.timesPutBack - 1).save(in: edit.db)
    }
    return record.timesPutBack
  }

  // Whether the entry that a task's count calls for is there already and can't be its next one, or was made and has
  // been erased since, whose ID nothing can use again.
  private func isSpent(
    _ record: SyncRecord,
    isToDo: Bool,
    on template: HeldTask,
    in edit: RecordEdit
  ) throws -> Bool {
    guard let next = try edit.fetch(.task, record.nextEntryID) else {
      return isToDo && record.integer(.scheduled).map { $0 >= record.timesPutBack } ?? false
    }
    return next.isTakenBack || isToDo && !(next.isToDo && next.id(.template) == template.id)
  }

  // Whether nobody has changed what a template made since it did, the tasks of a project included. One that
  // someone moved out names the project no more, so each is found by its ID, which follows from the project's and
  // that of the template's task. Every template counts, since hiding one can cut a project from it. One that
  // someone deleted counts as changed even once nobody can put it back.
  func isAsMade(_ entry: HeldTask, in db: Database) throws -> Bool {
    guard entry.record.isAsMade, entry.deletedTasks.isEmpty,
      entry.tasks.allSatisfy(\.isAsMade)
    else { return false }
    guard entry.record.isProject else { return true }
    let named = Set(entry.tasks.map(\.id))
    let others = try String.fetchAll(db, sql: "SELECT id FROM template WHERE project IS NOT NULL")
      .compactMap(UUID.init(uuidString:)).map(entry.record.copyID).filter { !named.contains($0) }
    // As one read, since every change on the phone asks this again of each entry that was taken back.
    return
      try SQLRequest<String>(
        literal: "SELECT id FROM task WHERE id IN \(others.map(\.uuidString))"
      )
      .fetchAll(db).compactMap(UUID.init(uuidString:))
      .allSatisfy { id in
        guard let copy = try RecordColumns.fetch(.task, id: id, in: db) else { return true }
        return copy.isAsMade && !copy.isDeleted
      }
  }

  // Has what a template made count as changed, by a write that says nothing new and loses to whatever people do
  // to it.
  func countAsChanged(_ entry: SyncRecord, in edit: inout RecordEdit) {
    guard entry.isAsMade else { return }
    let afterMaking = SyncClock(time: 1, counter: 0, phone: edit.phone)
    edit.write(entry, [.timesPutBack: .integer(0)], clock: afterMaking)
  }

  // Copies a task or template, with the tasks of a project, to another record. `values` are what it holds in
  // place of the dates and the rest. Without a clock, it replaces all that the record held.
  private func copy(
    _ held: HeldTask,
    to copy: SyncRecord,
    with values: [FieldName: FieldValue],
    clock: SyncClock?,
    in edit: inout RecordEdit
  ) throws {
    try self.copy(
      held.record,
      to: copy,
      with: held.record.belonging.merging(values) { $1 },
      clock: clock,
      in: &edit
    )
    let last = clock == nil ? try fetchEither(copy.id, in: edit.db) : nil
    var copies: Set<UUID> = []
    for task in held.tasks {
      var id = copy.copyID(of: task.id)
      if let made = last?.record.fields[.title]?.clock, try edit.fetch(copy.type, id) == nil {
        // It may have had one that was erased since, whose ID nothing can use again.
        id = RecordID.derived(key: "copy:\(copy.id):\(task.id):\(made)")
      }
      copies.insert(id)
      let place: [FieldName: FieldValue] = [
        .project: .id(copy.id), .position: task.value(.position),
      ]
      try self.copy(
        task,
        to: SyncRecord(type: copy.type, id: id),
        with: held.belonging(of: task).merging(place) { $1 },
        clock: clock,
        in: &edit
      )
    }
    for task in last?.tasks ?? [] where !copies.contains(task.id) {
      edit.write(task, [.deleted: .bool(true)])
    }
  }

  private func copy(
    _ record: SyncRecord,
    to copy: SyncRecord,
    with values: [FieldName: FieldValue],
    clock: SyncClock?,
    in edit: inout RecordEdit
  ) throws {
    let last = clock == nil ? try edit.fetch(copy.type, copy.id) : nil
    var values = record.content.merging(values) { $1 }
    if last?.deleted == true { values[.deleted] = .bool(false) }
    edit.write(copy, values, clock: clock)
    var items: Set<UUID> = []
    for (id, item) in record.items(.checklist) where item.fields[.text] != nil {
      var id = id
      // Nothing brings back one that was removed.
      while last?.hasRemoved(id) == true { id = RecordID.derived(key: "item:\(id)") }
      items.insert(id)
      edit.write(
        copy.type,
        copy.id,
        .checklist,
        item: id,
        [.text: item.value(.text), .position: item.value(.position)],
        clock: clock
      )
    }
    for id in (last?.items(.checklist) ?? [:]).keys where !items.contains(id) {
      edit.remove(copy.type, copy.id, .checklist, item: id)
    }
  }
}

extension Chains {
  // What a template that is made from a task, as that is now, holds beside its words. It leaves out how the
  // task repeats by itself, and a pick that doesn't count.
  func templateValues(
    for original: HeldTask,
    at now: Date,
    in calendar: Calendar
  ) -> [FieldName: FieldValue] {
    var values = TemplateDates(original.record.turn(at: now), in: calendar).values
    values[.repeats] = scheduled(by: original.record)?.pick.value ?? .null
    return values
  }
}

extension SyncRecord {
  // What a copy of it says, beside its checklist.
  var content: [FieldName: FieldValue] {
    var values: [FieldName: FieldValue] = [
      .title: .string(string(.title)), .note: .string(string(.note)), .photo: value(.photo),
    ]
    if isProject { values[.isProject] = .bool(true) }
    for field in [FieldName.notifyWhenStarts, .notifyWhenDue, .notifyWhenDone] {
      values[field] = .bool(bool(field))
    }
    return values
  }

  // Whose list a copy of it is on, and who may see that.
  var belonging: [FieldName: FieldValue] {
    guard let list = id(.list).flatMap(Person.init(id:)) else { return [:] }
    return list.marking(isPrivate)
      .merging([.list: .id(list.id), .assignedBy: .id(assigner ?? list.id)]) { $1 }
  }

  fileprivate func hasRemoved(_ item: UUID) -> Bool {
    guard case .items(let items) = value(.checklist) else { return false }
    return items[item]?.isRemoved == true
  }
}

extension HeldTask {
  // Whose list a copy of a task in this project is on, who may see it, and who assigned the task itself. One that
  // has yet to follow the project to another list is from whoever moved that, as it will be once a phone settles
  // it.
  fileprivate func belonging(of task: SyncRecord) -> [FieldName: FieldValue] {
    var values = record.belonging
    if task.id(.list) == record.id(.list) { values[.assignedBy] = task.belonging[.assignedBy] }
    return values
  }
}
