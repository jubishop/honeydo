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
      let gone = try [held.record] + timesDeleted(with: held, in: edit.db)
      var along: [SyncRecord] = []
      for project in gone where project.isProject {
        let named = try RecordColumns.fetchAll(
          project.type,
          where: .project,
          is: project.id,
          in: edit.db
        )
        along += named.filter { $0.wentWith(project) }
        for task in named where !task.wentWith(project) { Self.leaveProject(task, in: &edit) }
      }
      try forget(gone + along, in: &edit)
      // Each by itself, so that one that was put back keeps no other.
      for record in gone { try edit.erase(unit(of: record, in: edit)) }
    }
  }

  // What goes with a record: for a project, each task that went with it, among them any that this phone lacks.
  private func unit(of record: SyncRecord, in edit: RecordEdit) throws -> [RecordKey] {
    let along = try record.tasksDeletedAlong
      .filter { id in try edit.fetch(record.type, id)?.wentWith(record) ?? true }
      .sorted { $0.uuidString < $1.uuidString }
    return ([record.id] + along).map { RecordKey(type: record.type, id: $0) }
  }

  // Leaves nothing of the tasks among these in the history of the project of each, or of any that it was in before,
  // but for a project that goes too. It takes them all at once, since a task that was done for years has hundreds of
  // times that go with it.
  private func forget(_ gone: [SyncRecord], in edit: inout RecordEdit) throws {
    let tasks = gone.filter { !$0.isProject && !$0.isTemplate }
    guard !tasks.isEmpty else { return }
    let ids = Set(gone.map(\.id))
    for project in try heldTasks(in: edit.db)
    where project.record.isProject && !ids.contains(project.id) {
      var history = project.writtenHistory
      let past = Set(tasks.map(\.id).filter { history?.contains($0) ?? false })
      // The other phone may still write one with a task, not having heard that it is gone.
      for task in tasks where past.contains(task.id) || task.projectID == project.id {
        edit.remove(.task, project.id, .checklist, item: task.id)
      }
      guard !past.isEmpty else { continue }
      history?.remove(past)
      if let history { write(history, of: project.record, laterBy: 1, in: &edit) }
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
