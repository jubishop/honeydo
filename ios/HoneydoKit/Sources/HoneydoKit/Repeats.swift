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
    _ record: SyncRecord,
    by rule: RepeatRule,
    at time: Int,
    completer: Person?,
    from told: PushTurn? = nil,
    in edit: inout RecordEdit
  ) throws {
    var values = try next(after: record, by: rule, at: time, from: told, in: &edit)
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
        checked: record.checkedItems(at: date)
      )
    )
    values[.history] = history.value
    let checklist = record.checklist(at: date)
    if !checklist.isEmpty, var items = record.itemHistory(at: date) {
      items.add(.done(time), checklist)
      values[.itemHistory] = items.value
    }
    if let completer { values[.completedBy] = .id(completer.id) }
    edit.write(.task, record.id, values)
  }

  // Takes the last time that a repeating task was done out of its history, with the items it had then, and
  // gives it back the dates and checks of that turn, unless that was too many times ago to know them.
  func putBack(_ record: SyncRecord, by rule: RepeatRule, in edit: inout RecordEdit) {
    var history = record.history
    guard let done = history.done.last else { return }
    var values: [FieldName: FieldValue] = [.snoozedUntil: .null]
    if var items = record.itemHistory(at: now) {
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
        uncheck(record, asOf: start, in: &edit)
        for item in record.checkedItems(at: now) ?? [] {
          edit.write(.task, record.id, .checklist, item: item, [.done: .bool(true)])
        }
      } else if let checked = undo.checked {
        check(only: checked, of: record, in: &edit)
      }
    }
    values[.history] = history.value
    edit.write(.task, record.id, values)
  }

  // Deletes the turn that a repeating task is on, by moving the task to the next.
  func deleteTurn(_ id: UUID) throws {
    try store.edit { edit in
      let (record, task) = try held(id, in: edit)
      guard let rule = task.repeats, !task.isCompleted else { return }
      let values = try next(after: record, by: rule, at: edit.now, in: &edit)
      edit.write(.task, id, values)
    }
  }

  // Unchecks a repeating task's items for its next turn, and returns what else that writes. One that is
  // still to start goes on top when it does.
  private func next(
    after record: SyncRecord,
    by rule: RepeatRule,
    at time: Int,
    from told: PushTurn? = nil,
    in edit: inout RecordEdit
  ) throws -> [FieldName: FieldValue] {
    let date = Date(milliseconds: time)
    keepMissedTurns(of: record, by: date, in: &edit)
    check(only: [], of: record, in: &edit)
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
            AND completedAt IS NOT NULL AND repeats IS NOT NULL ORDER BY id
          """,
        arguments: [person.id.uuidString]
      )
      .compactMap(UUID.init(uuidString:))
  }

  // Checks those off as of when each was completed, by whoever did, which an older build doesn't say.
  func checkOffCompletedRepeats() throws {
    try store.edit(byPerson: false) { edit in
      for id in try Self.completedRepeats(in: edit.db) {
        guard let record = try edit.fetch(.task, id), let rule = record.repeats,
          let time = record.integer(.completedAt)
        else { continue }
        try checkOff(
          record,
          by: rule,
          at: time,
          completer: record.completer(in: .completedAt),
          in: &edit
        )
      }
    }
  }
}
