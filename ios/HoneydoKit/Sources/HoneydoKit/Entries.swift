import AppSync
import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync

// What becomes of an ordinary task, and of the entry that comes after one that schedules another.
extension Household {
  // Completes a task as of the edit.
  func complete(_ held: HeldTask, in edit: inout RecordEdit) throws {
    edit.write(.task, held.id, Self.completion(in: edit))
    try makeNext(after: held.record, at: edit.now, in: &edit)
  }

  // What completing an ordinary task writes.
  static func completion(in edit: RecordEdit) -> [FieldName: FieldValue] {
    [.completedAt: .integer(edit.now), .completedBy: .id(edit.member)]
  }

  // Puts a completed task, or one that was skipped, back on its list, and takes away the entry that came of it,
  // unless someone did, skipped, or changed that since.
  func putBack(_ held: HeldTask, in edit: inout RecordEdit) throws {
    let record = held.record
    var values: [FieldName: FieldValue] = [:]
    if record.integer(.completedAt) != nil { values[.completedAt] = .null }
    // Also when another phone had brought it back unheard, since the server reminds of no time from before this write.
    if record.deleted || record.isSkipped { values[.deleted] = .bool(false) }
    if record.isSkipped || record.pick != nil || record.integer(.scheduled) != nil {
      values[.timesPutBack] = .integer(record.timesPutBack + 1)
      if try takeBack(record.nextEntryID, in: &edit) {
        try KeptNext(task: record.id, timesPutBack: record.timesPutBack).save(in: edit.db)
      }
    }
    edit.write(.task, record.id, values)
  }

  // Takes away an entry that another one made, unless someone did, skipped, or changed it since, and returns
  // whether it did.
  @discardableResult
  func takeBack(_ id: UUID, in edit: inout RecordEdit) throws -> Bool {
    guard let entry = try fetchTask(id, in: edit.db), !entry.record.isDeleted,
      try isAsMade(entry, in: edit.db)
    else { return false }
    edit.write(.task, id, Self.deletion(of: entry).merging([.takenBack: .bool(true)]) { $1 })
    return true
  }

  // What anything that takes a task off its list writes. A project's tasks go with it.
  private static func deletion(of held: HeldTask) -> [FieldName: FieldValue] {
    var values: [FieldName: FieldValue] = [.deleted: .bool(true)]
    if held.record.isProject { values[.deletedTasks] = .idSet(Set(held.tasks.map(\.id))) }
    return values
  }

  // Goes on to the entry that checking this one off would make, without doing it.
  func skip(_ held: HeldTask, by pick: Pick, in edit: inout RecordEdit) throws {
    let day = pick.day(skipping: held.record.writtenTurn, at: Date(milliseconds: edit.now))
    let values: [FieldName: FieldValue] = [.deletedBy: .id(edit.member), .skipped: .bool(true)]
    edit.write(.task, held.id, Self.deletion(of: held).merging(values) { $1 })
    try makeNext(after: held.record, waitingFrom: day, at: edit.now, in: &edit)
  }

  // Deletes a task, which either person can then put back for a while. A project goes with all its tasks,
  // which come back with it. A completed one goes with every other time that the same task was done.
  func delete(_ id: UUID) throws {
    try store.edit { edit in
      let held = try held(id, in: edit).held
      // What schedules a template would go on making entries of it.
      guard !held.record.isTemplate || held.project != nil else { throw Failure.missing }
      if let project = held.project {
        try keepMissedTurns(of: held, by: now, in: &edit)
        // It stays changed once nothing is left of the task that tells of it.
        if !project.isTemplate { countAsChanged(project, in: &edit) }
      }
      var gone = [held]
      if held.project == nil, held.isCompleted {
        gone += try chains(in: edit.db).entries(of: held.record.templateID)
          .filter { $0.isCompleted && $0.id != id }
      }
      for held in gone {
        let values = Self.deletion(of: held).merging([.deletedBy: .id(edit.member)]) { $1 }
        edit.write(held.record, values)
      }
    }
  }

  // Puts a deleted task back where it was, with everything it held and every other time it was done that went
  // with it. One that the other person has put back by now stays as it is.
  func restore(_ id: UUID) throws {
    try store.edit { edit in
      guard let held = try fetchEither(id, in: edit.db) else { throw Failure.missing }
      let record = held.record
      guard record.isDeleted else { return }
      guard DeletedTask(held, holding: [], at: now, in: calendar) != nil else {
        throw Failure.missing
      }
      if record.isSkipped {
        try putBack(held, in: &edit)
        return
      }
      for record in try [record] + timesDeleted(with: held, in: edit.db) {
        edit.write(record, [.deleted: .bool(false)])
      }
    }
  }

  // The other times that a task was done, for one that was deleted along with them.
  func timesDeleted(with held: HeldTask, in db: Database) throws -> [SyncRecord] {
    let record = held.record
    guard held.project == nil, record.integer(.completedAt) != nil else { return [] }
    return try chains(in: db).entries.values.map(\.record)
      .filter { other in
        other.id != record.id && other.templateID == record.templateID && other.isDeleted
          && other.integer(.completedAt) != nil
          && other.fields[.deleted]?.clock == record.fields[.deleted]?.clock
      }
  }

  // The tasks on the person's list that are completed or skipped, and whose pick has yet to make the entry after
  // them: checked off by an older build, or by a notification's Done on a phone that lacked the task or its
  // template, or done or skipped on one that hadn't heard that someone put them back, which took that entry. One
  // that was never put back lost none.
  func owedEntries(in db: Database) throws -> [UUID] {
    guard let person = try Self.person(db) else { return [] }
    return
      try String.fetchAll(
        db,
        sql: """
          SELECT id FROM task WHERE list = ? AND (completedAt IS NOT NULL OR skipped = 1)
            AND repeats IS NOT NULL AND project IS NULL
            AND (scheduled IS NOT IFNULL(timesPutBack, 0) OR timesPutBack > 0) ORDER BY id
          """,
        arguments: [person.id.uuidString]
      )
      .compactMap(UUID.init(uuidString:))
      .filter { id in
        guard let record = try fetchTask(id, in: db)?.record else { return false }
        return try owesNext(record, in: db)
      }
  }

  // Whether a completed or skipped task has yet to make the entry after it, whosever list it is on.
  func owesNext(_ record: SyncRecord, in db: Database) throws -> Bool {
    guard let pick = record.pick, let pickedAt = record.fields[.repeats]?.clock,
      let leftAt = record.whenLeft, pickedAt <= leftAt,
      let template = try fetchTemplate(pick.template, in: db),
      template.record.isPrivate == record.isPrivate, template.record.fields[.title] != nil
    else { return false }
    return try record.integer(.scheduled) != record.timesPutBack
      || fetchTask(record.nextEntryID, in: db)?.record.isTakenBack == true
  }

  // Makes those entries.
  func makeOwedEntries() throws {
    try store.edit(byPerson: false) { edit in
      for id in try owedEntries(in: edit.db) {
        guard let record = try fetchTask(id, in: edit.db)?.record else { continue }
        try makeOwedNext(after: record, in: &edit)
      }
    }
  }

  // Makes the entry that a task owes, as of when that was completed or skipped, and returns what `makeNext` does.
  @discardableResult
  func makeOwedNext(after record: SyncRecord, in edit: inout RecordEdit) throws -> Int? {
    guard let leftAt = record.whenLeft else { return nil }
    let time = record.isSkipped ? leftAt.time : record.integer(.completedAt) ?? leftAt.time
    let day =
      record.isSkipped
      ? record.pick?.day(skipping: record.writtenTurn, at: Date(milliseconds: time)) : nil
    return try makeNext(after: record, waitingFrom: day, at: time, in: &edit)
  }
}

extension SyncRecord {
  // The write that completed or skipped it, or nil for one that is to do or that someone deleted.
  fileprivate var whenLeft: SyncClock? {
    if isSkipped { return fields[.skipped]?.clock }
    return isDeleted || integer(.completedAt) == nil ? nil : fields[.completedAt]?.clock
  }
}
