import AppSync
import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync

// What becomes of a repeating task when a turn of it is done or deleted.
extension Household {
  // Moves a repeating task to its next turn, and adds the time that this one was done to its history,
  // with what putting it back takes. `completer` is who did it, or nil when that is unknown. `told` is
  // the turn that a notification was about, when it was done from one.
  func checkOff(
    _ held: HeldTask,
    by rule: RepeatRule,
    at time: Int,
    completer: Person?,
    from told: PushTurn? = nil,
    in edit: inout RecordEdit
  ) throws {
    let record = held.record
    var values = try next(after: held, by: rule, at: time, from: told, in: &edit)
    var position: String?
    if values[.position] != nil, record.fields[.position] != nil {
      position = record.string(.position)
    }
    let date = Date(milliseconds: time)
    var history = record.history
    history.add(
      time,
      undo: History.Undo(
        turn: record.writtenTurn,
        position: position,
        completer: record.completer(in: .history),
        // Each of a project's tasks has its own.
        checked: record.isProject ? [] : held.checkedItems(at: date)
      )
    )
    values[.history] = history.value
    let found = held.items(at: date)
    if !found.isEmpty, var items = held.itemHistory(at: date) {
      items.add(.done(time), found)
      values[.itemHistory] = items.value
    }
    for task in held.tasks { keepChecks(of: HeldTask(task, in: record), at: time, in: &edit) }
    if let completer { values[.completedBy] = .id(completer.id) }
    edit.write(.task, record.id, values)
  }

  // Keeps what is checked off of a project's task on the task, for putting the project back on the turn that
  // was done at a time.
  private func keepChecks(of held: HeldTask, at time: Int, in edit: inout RecordEdit) {
    let date = Date(milliseconds: time)
    let (completedAt, checked) = (held.completedAt(at: date), held.checkedItems(at: date) ?? [])
    guard completedAt != nil || !checked.isEmpty else { return }
    var checks = held.record.turnChecks
    checks.add(
      time,
      completedAt: completedAt,
      completer: completedAt == nil ? nil : held.record.completer(in: .completedAt),
      checked: checked
    )
    edit.write(.task, held.id, [.turnChecks: checks.value])
  }

  // Takes the last time that a repeating task was done out of its history, with the items it had then, and
  // gives it back the dates and checks of that turn, unless that was too many times ago to know them.
  func putBack(_ held: HeldTask, by rule: RepeatRule, in edit: inout RecordEdit) {
    let record = held.record
    var history = record.history
    guard let done = history.done.last else { return }
    var values: [FieldName: FieldValue] = [.snoozedUntil: .null]
    if var items = held.itemHistory(at: now) {
      items.removeDone(at: done)
      if items != record.itemHistory { values[.itemHistory] = items.value }
    }
    if let undo = history.removeLast() {
      values.merge(undo.turn.values) { $1 }
      if let position = undo.position { values[.position] = .string(position) }
      if let completer = undo.completer { values[.completedBy] = .id(completer.id) }
      if let start = rule.tookOver(from: undo.turn, at: now), start.milliseconds > done {
        // The one that was done has made way since, and the checks are of the turn that took over. Those
        // made before it did would count for a turn before it.
        uncheck(held, asOf: start, in: &edit)
        keepChecks(of: held, in: &edit)
      } else if record.isProject {
        for task in held.allTasks { putBack(task, on: done, in: &edit) }
      } else if let checked = undo.checked {
        check(only: checked, of: record, in: &edit)
      }
    }
    values[.history] = history.value
    edit.write(.task, record.id, values)
  }

  // Gives a project's task back what was checked off of it in the turn that was done at a time.
  private func putBack(_ task: SyncRecord, on done: Int, in edit: inout RecordEdit) {
    var checks = task.turnChecks
    let turn = checks[done]
    var values: [FieldName: FieldValue] = [
      .completedAt: turn?.completedAt.map(FieldValue.integer) ?? .null
    ]
    if let completer = turn?.completer { values[.completedBy] = .id(completer.id) }
    if turn != nil {
      checks.remove(done)
      values[.turnChecks] = checks.value
    }
    edit.write(.task, task.id, values)
    check(only: turn?.checked ?? [], of: task, in: &edit)
  }

  // Unchecks all there is to check off of a task: the items of its checklist or, for a project, its tasks
  // and theirs. `start` is when the turn it is on took over from a missed one, for an edit that writes that
  // turn's dates. Every check from before then goes, even one that this phone hasn't heard of, and those made
  // since stay. Without it, all of them go.
  func uncheck(_ held: HeldTask, asOf start: Date? = nil, in edit: inout RecordEdit) {
    let clock = start.map {
      SyncClock(time: $0.milliseconds, counter: 0, phone: edit.phone)
    }
    let isInProject = held.project != nil
    for task in held.record.isProject ? held.allTasks : [held.record] {
      if held.record.isProject || isInProject {
        edit.write(.task, task.id, [.completedAt: .null], clock: clock)
      }
      for item in task.items(.checklist).keys {
        edit.write(.task, task.id, .checklist, item: item, [.done: .bool(false)], clock: clock)
      }
    }
  }

  // Writes what is checked off of a task again, for an edit after which only what comes since counts.
  func keepChecks(of held: HeldTask, in edit: inout RecordEdit) {
    let tasks =
      held.record.isProject
      ? held.tasks.map { HeldTask($0, in: held.record) } : [held]
    for task in tasks {
      if let time = task.completedAt(at: now) {
        var values: [FieldName: FieldValue] = [.completedAt: .integer(time)]
        if let completer = task.record.completer(in: .completedAt) {
          values[.completedBy] = .id(completer.id)
        }
        edit.write(.task, task.id, values)
      }
      for item in task.checkedItems(at: now) ?? [] {
        edit.write(.task, task.id, .checklist, item: item, [.done: .bool(true)])
      }
    }
  }

  // Deletes the turn that a repeating task is on, by moving the task to the next.
  func deleteTurn(_ id: UUID) throws {
    try store.edit { edit in
      let (held, task) = try held(id, in: edit)
      guard let rule = task.repeats, !task.isCompleted else { return }
      let values = try next(after: held, by: rule, at: edit.now, in: &edit)
      edit.write(.task, id, values)
    }
  }

  // Unchecks a repeating task for its next turn, and returns what else that writes. One that is still to
  // start goes on top when it does.
  private func next(
    after held: HeldTask,
    by rule: RepeatRule,
    at time: Int,
    from told: PushTurn? = nil,
    in edit: inout RecordEdit
  ) throws -> [FieldName: FieldValue] {
    let (record, date) = (held.record, Date(milliseconds: time))
    try keepMissedTurns(of: held, by: date, in: &edit)
    uncheck(held, in: &edit)
    let turn = rule.next(
      after: record.writtenTurn,
      doneAt: date,
      from: told?.day
    )
    // Each date that either turn has. One can be of the turn that was moved alone.
    var values = turn.values.filter { field, value in
      value != .null || (Turn.dates.contains(field) && record.value(field) != .null)
    }
    values[.snoozedUntil] = .null
    // An older build may have completed this turn too.
    values[.completedAt] = .null
    if isAhead(turn.start), let list = record.id(.list).flatMap(Person.init(id:)) {
      values[.position] = .string(try positionOnTop(of: list, startingAt: turn.start, in: edit))
    }
    return values
  }

  // The day of the turn after the one a repeating task is on, as a sentence goes on with it: "today",
  // "tomorrow", or "yesterday", else the date, with its year only when that is a year or more away.
  // Nil for an ordinary task.
  func nextDay(of task: TaskItem) -> String? {
    guard !task.isCompleted,
      let next = task.repeats?.next(after: task.turn, doneAt: now).date?.day(in: calendar)
    else { return nil }
    let days = abs(next.days(after: Day(now, in: calendar)))
    if days <= 1 { return next.text(at: now, in: calendar).lowercased() }
    let style = Date.FormatStyle(calendar).weekday(.abbreviated).month(.abbreviated).day()
    return next.start(in: calendar).formatted(days < 365 ? style : style.year())
  }

  // The repeating tasks on the person's list that were completed as an ordinary one is: by an older
  // build, or by a notification's Done on a phone that didn't have the task yet.
  static func completedRepeats(in db: Database) throws -> [UUID] {
    guard let person = try person(db) else { return [] }
    return
      try String.fetchAll(
        db,
        sql: """
          SELECT id FROM task WHERE list = ? AND title IS NOT NULL AND deleted IS NOT 1
            AND completedAt IS NOT NULL AND repeats IS NOT NULL AND project IS NULL ORDER BY id
          """,
        arguments: [person.id.uuidString]
      )
      .compactMap(UUID.init(uuidString:))
  }

  // Checks those off as of when each was completed, by whoever did, which an older build doesn't say.
  func checkOffCompletedRepeats() throws {
    try store.edit(byPerson: false) { edit in
      for id in try Self.completedRepeats(in: edit.db) {
        guard let held = try fetchTask(id, in: edit.db), let rule = held.record.repeats,
          let time = held.record.integer(.completedAt)
        else { continue }
        try checkOff(
          held,
          by: rule,
          at: time,
          completer: held.record.completer(in: .completedAt),
          in: &edit
        )
      }
    }
  }
}
