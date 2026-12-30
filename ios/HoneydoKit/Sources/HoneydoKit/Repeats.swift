import AppSync
import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync

extension SyncRecord {
  // The `turnChecks` of a project's task once a turn ended at a time with nobody doing it, with who completed
  // the task before this clock.
  fileprivate func turnChecks(passedAt end: Int, before clock: SyncClock) -> TurnChecks {
    var checks = turnChecks
    let isBefore = fields[.completedAt].map { $0.clock < clock } ?? false
    checks.pass(
      end,
      completedAt: isBefore ? integer(.completedAt) : nil,
      completer: isBefore ? completer(in: .completedAt) : nil
    )
    return checks
  }

  // The same once a missed turn made way for one that began at this clock. They have one entry for a turn, so
  // they stay as they are once they have it.
  fileprivate func turnChecks(passedBy start: SyncClock) -> TurnChecks {
    guard !turnChecks.ended.contains(where: { $0.done >= start.time }) else { return turnChecks }
    return turnChecks(passedAt: start.time, before: start)
  }
}

extension RecordEdit {
  // The clock that a turn began at when it took over from a missed one, which every write from before then is
  // earlier than.
  fileprivate func clock(from start: Date) -> SyncClock {
    SyncClock(time: start.milliseconds, counter: 0, phone: phone)
  }
}

// What becomes of a repeating task when a turn of it is done or skipped.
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
    let next = rule.next(
      after: record.writtenTurn,
      doneAt: Date(milliseconds: time),
      from: told?.day
    )
    var values = try moveOn(held, to: next, at: time, in: &edit)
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
    for task in held.allTasks { keepChecks(of: HeldTask(task, in: record), at: time, in: &edit) }
    if let completer { values[.completedBy] = .id(completer.id) }
    edit.write(.task, record.id, values)
  }

  // Keeps what is checked off of a project's task on the task, for putting the project back on the turn that
  // was done at a time, and for the server, as for one that nobody did.
  private func keepChecks(of held: HeldTask, at time: Int, in edit: inout RecordEdit) {
    let date = Date(milliseconds: time)
    let (completedAt, checked) = (held.completedAt(at: date), held.checkedItems(at: date) ?? [])
    let start = held.project?.tookOver(at: date).map(edit.clock(from:))
    var checks = start.map(held.record.turnChecks(passedBy:)) ?? held.record.turnChecks
    checks.add(
      time,
      completedAt: completedAt,
      completer: completedAt == nil ? nil : held.record.completer(in: .completedAt),
      checked: checked
    )
    edit.write(.task, held.id, [.turnChecks: checks.value])
  }

  // Keeps who completed a project's task in a turn that ended with nobody doing it, before an edit clears or
  // replaces that. The server may not have heard of it, and tells whoever assigned the task. One that this
  // phone knows nobody to have completed gets an entry too, since the server may know better, and then goes by
  // it to tell the next time from that one. The write is only just later than the one it adds to, so it loses to
  // what another phone kept meanwhile for putting the project back. The server reads it all the same.
  private func keepPassedTurn(
    _ checks: TurnChecks,
    of task: SyncRecord,
    in edit: inout RecordEdit
  ) {
    guard checks != task.turnChecks else { return }
    let clock = edit.justAfter(task, writing: [.turnChecks])
    edit.write(.task, task.id, [.turnChecks: checks.value], clock: clock)
  }

  // The same for a project's task that is completed again, if the turn it was done in has made way by a time.
  func keepPassedTurn(of held: HeldTask, by time: Date, in edit: inout RecordEdit) {
    guard let start = held.project?.tookOver(at: time) else { return }
    let checks = held.record.turnChecks(passedBy: edit.clock(from: start))
    keepPassedTurn(checks, of: held.record, in: &edit)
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
      if items != held.writtenHistory { values[.itemHistory] = items.value }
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
    let clock = start.map(edit.clock(from:))
    let isInProject = held.project != nil
    for task in held.record.isProject ? held.allTasks : [held.record] {
      if held.record.isProject || isInProject {
        if let clock { keepPassedTurn(task.turnChecks(passedBy: clock), of: task, in: &edit) }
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

  // Goes on to the turn after the one that someone was asked about, or to another task's next entry, without
  // doing that one. Nothing tells of it, in the history or to whoever assigned the task. Once the task is on
  // another turn, or done, as when the other person did it meanwhile, this changes nothing.
  func skip(_ question: SkipQuestion) throws {
    try store.edit { edit in
      let (held, task) = try heldTask(question.task, in: edit)
      if let pick = question.pick {
        let scheduled = try chains(in: edit.db).scheduled(by: held.record)
        guard !task.isCompleted, scheduled?.pick == pick else { return }
        try skip(held, by: pick, in: &edit)
        return
      }
      guard task.hasNext, let rule = task.repeats, rule.day(of: task.turn) == question.turn else {
        return
      }
      let next = rule.next(
        skipping: held.record.writtenTurn,
        at: Date(milliseconds: edit.now)
      )
      for task in held.allTasks {
        let checks = task.turnChecks(passedAt: edit.now, before: edit.clock)
        keepPassedTurn(checks, of: task, in: &edit)
      }
      edit.write(.task, task.id, try moveOn(held, to: next, at: edit.now, in: &edit))
    }
  }

  // Unchecks a repeating task for its next turn, and returns what else that writes. One that is still to
  // start goes on top when it does.
  private func moveOn(
    _ held: HeldTask,
    to turn: Turn,
    at time: Int,
    in edit: inout RecordEdit
  ) throws -> [FieldName: FieldValue] {
    let record = held.record
    try keepMissedTurns(of: held, by: Date(milliseconds: time), in: &edit)
    uncheck(held, in: &edit)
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

  // The repeating tasks on the person's list that were completed as an ordinary one is: by an older
  // build, or by a notification's Done on a phone that didn't have the task yet.
  static func completedRepeats(in db: Database) throws -> [UUID] {
    guard let person = try person(db) else { return [] }
    return
      try String.fetchAll(
        db,
        sql: """
          SELECT id FROM task WHERE list = ? AND title IS NOT NULL AND completedAt IS NOT NULL
            AND repeats IS NOT NULL AND json_extract(repeats, '$.from') IS NOT ?
            AND project IS NULL ORDER BY id
          """,
        arguments: [person.id.uuidString, Pick.from]
      )
      .compactMap(UUID.init(uuidString:))
      .filter { id in
        guard let record = try RecordColumns.fetch(.task, id: id, in: db) else { return false }
        return !record.isDeleted && record.repeats != nil
      }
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
