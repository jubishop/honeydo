import AppSync
import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync

// Keeping the next entry of a task that is gone for good. Whoever put that task back without having heard so took
// the entry away with it, and nothing is left to make another. Only a phone that has heard of both can tell, which
// is the one that syncs last: the one that permanently deleted the task, or the one that put it back.
extension Household {
  // Has the entry stay that a task scheduled which this edit permanently deletes, if nobody has changed it, and
  // makes the one that it owes, since nothing can once the task is gone. A task that is to do as this phone knows
  // it has none to keep, even one that was put back here before.
  func keepNext(after record: SyncRecord, in edit: inout RecordEdit) throws {
    guard !record.isTemplate else { return }
    try KeptNext.drop(record.id, in: edit.db)
    guard record.projectID == nil else { return }
    // One that was done owes its next entry also once someone deleted it.
    let left = record.isSkipped ? record : record.undeleted
    if try owesNext(left, in: edit.db) {
      guard let timesPutBack = try makeOwedNext(after: left, in: &edit) else { return }
      try KeptNext(task: record.id, timesPutBack: timesPutBack).save(in: edit.db)
    } else if let next = try edit.fetch(.task, record.nextEntryID), next.isAsMade, !next.isDeleted {
      try KeptNext(task: record.id, timesPutBack: record.timesPutBack).save(in: edit.db)
    }
  }

  // Brings back each such entry that was taken away, once the server has answered all that this phone sent. If it
  // kept the task, that calls for its next entry by itself. If someone did the task again after they put it back,
  // the entry that this made stays instead. One that the routine went on from, though putting the task back was to
  // take it away, is the only one to stay, as when another phone that hadn't heard of a later one has brought it
  // back. A phone that lacks the entry's template lacks the task only because the other person hid them all.
  func settleNext() throws {
    guard try store.read(KeptNext.canSettle) else { return }
    try store.edit(byPerson: false) { edit in
      guard try KeptNext.canSettle(edit.db) else { return }
      for kept in try KeptNext.takeAll(in: edit.db)
      where try edit.fetch(.task, kept.task) == nil {
        let made = try kept.made(in: edit)
        guard let last = made.last, try edit.fetch(.template, last.templateID) != nil else {
          continue
        }
        let ongoing = try made.filter { try wentOn($0, in: edit.db) }
        if ongoing.contains(where: { $0.id != last.id && $0.bool(.takenBack) }) {
          try takeBack(last.id, in: &edit)
        } else if last.isTakenBack, ongoing.isEmpty {
          // It loses to whatever someone did since, and still counts as made. The other phone may bring back or make
          // another before it hears of this, so this one looks again once it has sent it.
          let clock = edit.justAfter(last, writing: [.deleted])
          edit.write(last, [.deleted: .bool(false)], clock: clock)
          try kept.save(in: edit.db)
        }
      }
    }
  }

  // Whether the routine goes on from an entry: it is still to do, or about to be back since someone changed a task
  // of it, or someone did or skipped it, even if putting back the one before it took it away since.
  private func wentOn(_ entry: SyncRecord, in db: Database) throws -> Bool {
    try !entry.isDeleted || entry.integer(.completedAt) != nil || entry.bool(.skipped)
      || revived(entry, in: db) != nil
  }
}

// A task of which one next entry stays if the task turns out to be gone for good, as this phone keeps it until then.
struct KeptNext {
  let task: UUID
  // How often the task had been put back when it made the first entry that can be the one.
  let timesPutBack: Int

  // Keeps it, unless this phone keeps an earlier entry of the task already.
  func save(in db: Database) throws {
    try db.execute(
      sql: "INSERT OR IGNORE INTO keptNext (task, timesPutBack) VALUES (?, ?)",
      arguments: [task.uuidString, timesPutBack]
    )
  }

  fileprivate static func drop(_ task: UUID, in db: Database) throws {
    try db.execute(sql: "DELETE FROM keptNext WHERE task = ?", arguments: [task.uuidString])
  }

  // That entry, and those that the task made after it.
  fileprivate func made(in edit: RecordEdit) throws -> [SyncRecord] {
    var made: [SyncRecord] = []
    while let next = try edit.fetch(
      .task,
      SyncRecord.nextEntryID(after: task, timesPutBack: timesPutBack + made.count)
    ) {
      made.append(next)
    }
    return made
  }

  // Whether there is any to settle and nothing waits to be sent.
  fileprivate static func canSettle(_ db: Database) throws -> Bool {
    guard try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM keptNext)") == true else {
      return false
    }
    return try Outbox.summary(db).isEmpty
  }

  fileprivate static func takeAll(in db: Database) throws -> [KeptNext] {
    let rows = try Row.fetchAll(db, sql: "SELECT task, timesPutBack FROM keptNext ORDER BY task")
    try db.execute(sql: "DELETE FROM keptNext")
    return rows.compactMap { row in
      guard let task = UUID(uuidString: row["task"]) else { return nil }
      return KeptNext(task: task, timesPutBack: row["timesPutBack"])
    }
  }
}
