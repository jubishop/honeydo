import AppSync
import AppSyncPhone
import Foundation
import HoneydoSync

extension SyncRecord {
  // What goes when a task goes where it has no dates, into Someday or a project.
  static let dating = timing + [.movedFrom, .usual]
}

// Putting a task into Someday, and taking it out onto its list.
extension Household {
  // Does either at once, as a swipe does. One that has a date or the like to lose by now stays where it is, and
  // so does one that someone completed.
  func setSomeday(_ id: UUID, _ isSomeday: Bool) throws {
    try store.edit { edit in
      let (held, task) = try heldTask(id, in: edit)
      guard isSomeday ? task.canWaitForSomeday : task.isSomeday && !task.isCompleted else { return }
      let position = try positionOnTop(of: task.list, inSomeday: isSomeday, in: edit)
      var values: [FieldName: FieldValue] = [
        .someday: .bool(isSomeday), .position: .string(position),
      ]
      if held.record.projectID != nil { values[.project] = .null }
      // None of its dates count, but those it was given in a project that went, or that another phone makes it
      // with, would come back.
      if isSomeday { takeDates(SyncRecord.timing, from: held.record, in: &edit) }
      edit.write(held.record, values)
    }
  }

  // What saving the form writes of a task that goes into Someday, stays there, or leaves it for `list`, from what
  // it would write of any other. A date that someone gave one since the form opened stays, and wins.
  func values(
    _ values: [FieldName: FieldValue],
    settlingSomedayOf record: SyncRecord,
    on list: Person,
    as draft: TaskDraft,
    over original: TaskDraft,
    in edit: inout RecordEdit
  ) throws -> [FieldName: FieldValue] {
    var values = values
    let moves = draft.isSomeday != original.isSomeday
    if moves { values[.someday] = .bool(draft.isSomeday) }
    if draft.project == nil, moves || values[.position] != nil {
      values[.position] = .string(
        try positionOnTop(
          of: list,
          inSomeday: draft.isSomeday,
          startingAt: draft.start,
          in: edit
        )
      )
    }
    guard draft.isSomeday else { return values }
    for field in SyncRecord.dating { values[field] = nil }
    if moves {
      // By their clocks, since the record can hold one that the form didn't show, such as a start that only a
      // turn that was missed since had. Nobody gave an entry those that another phone made it with.
      let had = SyncRecord.dating.filter { field in
        let clock = record.fields[field]?.clock
        return record.projectID != nil || clock == original.datesWritten[field]
          || clock?.isOfMaking == true
      }
      takeDates(had, from: record, in: &edit)
    }
    return values
  }

  // Takes these from a task, each only just later than someone gave it, so one that someone gives it meanwhile,
  // which this phone hasn't heard of, wins even if that was before. What another phone makes an entry with, which
  // nobody gave it, doesn't, even a date that the entry lacks here, as when its template got that since.
  private func takeDates(
    _ fields: [FieldName],
    from record: SyncRecord,
    in edit: inout RecordEdit
  ) {
    for field in fields {
      guard let last = record.fields[field], last.value != .null || last.clock.isOfMaking else {
        continue
      }
      let clock = max(edit.justAfter(record, writing: [field]), .afterMaking(on: edit.phone))
      edit.write(record, [field: .null], clock: clock)
    }
  }
}
