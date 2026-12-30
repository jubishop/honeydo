import AppSync
import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync

// Permanently deleting what someone deleted, and what becomes of what was left behind.
extension Household {
  // Permanently deletes a deleted task, from both people's phones and the server, with all that putting it back
  // would bring back. One that someone put back or permanently deleted meanwhile stays as it is. The server
  // keeps one that the other person put back first, and it comes back to this phone.
  func erase(_ id: UUID) throws {
    try store.edit { edit in
      guard let held = try fetchEither(id, in: edit.db),
        DeletedTask(held, holding: [], at: now, in: calendar) != nil
      else { return }
      for record in try [held.record] + timesDeleted(with: held, in: edit.db) {
        if record.isProject {
          let named = try RecordColumns.fetchAll(
            record.type,
            where: .project,
            is: record.id,
            in: edit.db
          )
          for task in named where !task.wentWith(record) { Self.leaveProject(task, in: &edit) }
        } else if !record.isTemplate {
          try forget(record, in: &edit)
        }
        // Each by itself, so that one that was put back keeps no other.
        try edit.erase(unit(of: record, in: edit))
      }
    }
  }

  // What goes with a record: for a project, each task that went with it, among them any that this phone lacks.
  private func unit(of record: SyncRecord, in edit: RecordEdit) throws -> [RecordKey] {
    let along = try record.tasksDeletedAlong
      .filter { id in try edit.fetch(record.type, id)?.wentWith(record) ?? true }
      .sorted { $0.uuidString < $1.uuidString }
    return ([record.id] + along).map { RecordKey(type: record.type, id: $0) }
  }

  // Leaves nothing of a task in the history of its project, or of any that it was in before.
  private func forget(_ task: SyncRecord, in edit: inout RecordEdit) throws {
    for project in try heldTasks(in: edit.db) where project.record.isProject {
      var history = project.writtenHistory
      let isInHistory = history?.contains(task.id) ?? false
      guard isInHistory || task.projectID == project.id else { continue }
      // The other phone may still write one with the task, not having heard that it is gone.
      edit.remove(.task, project.id, .checklist, item: task.id)
      guard isInHistory else { continue }
      history?.remove([task.id])
      if let history { write(history, of: project.record, adding: 1, in: &edit) }
    }
  }

  // Takes a task out of a project that is gone for good. It loses to a move into another that this phone hasn't
  // heard of.
  private static func leaveProject(_ task: SyncRecord, in edit: inout RecordEdit) {
    edit.write(task, [.project: .null], clock: edit.justAfter(task, writing: [.project]))
  }

  // The tasks that name a project that is gone for good and didn't go with it, as when one phone added a task
  // while another deleted the project. Each shows on its own list, but the other person's phone can't tell one
  // whose project is gone from one whose project they hid. So the phone of the person whose list it is on says so,
  // or any phone as soon as nobody can put the project back.
  func leftovers(in db: Database) throws -> [SyncRecord] {
    guard let person = try Self.person(db) else { return [] }
    return
      try String.fetchAll(
        db,
        sql: """
          SELECT task.id FROM task LEFT JOIN task AS held ON held.id = task.project
            WHERE task.project IS NOT NULL
              AND (held.id IS NULL AND task.list = ? OR held.deleted = 1)
            ORDER BY task.id
          """,
        arguments: [person.id.uuidString]
      )
      .compactMap(UUID.init(uuidString:))
      .compactMap { id in
        guard let task = try RecordColumns.fetch(.task, id: id, in: db), let named = task.projectID
        else { return nil }
        guard let project = try RecordColumns.fetch(.task, id: named, in: db) else { return task }
        guard let end = project.canRestoreUntil, end <= now.milliseconds else { return nil }
        return task.wentWith(project) ? nil : task
      }
  }

  // Takes those out of their projects. Only for a phone that has just heard all that the server has, since until
  // then a project can be missing because it has yet to come.
  func settleLeftovers() throws {
    guard try !store.read({ try leftovers(in: $0) }).isEmpty else { return }
    try store.edit(byPerson: false) { edit in
      for task in try leftovers(in: edit.db) { Self.leaveProject(task, in: &edit) }
    }
  }
}

extension Household {
  // What syncs this phone, and settles those as each cycle ends, before another can begin.
  func engine(
    for server: SyncServer,
    over transport: any HTTPTransport,
    reportingTo reporter: any SyncReporter,
    now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
  ) -> SyncEngine {
    SyncEngine(
      store: store,
      server: server,
      transport: transport,
      reporter: reporter,
      observer: LeftoverSettler(household: self, reporter: reporter),
      now: now
    )
  }
}

private struct LeftoverSettler: SyncObserver {
  let household: Household
  let reporter: any SyncReporter

  func cycleEnded(_ report: CycleReport) {
    guard report.failure == nil else { return }
    do {
      try household.settleLeftovers()
    } catch {
      reporter.report(.failure(error.reportedName))
    }
  }

  func photoMoved(_ report: PhotoReport) {}
}
