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
      for record in gone + along { try keepNext(after: record, in: &edit) }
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
      let history = project.writtenHistory
      let named = tasks.filter {
        $0.projectID == project.id || history?.contains($0.id) ?? false
      }
      leaveOut(Set(named.map(\.id)), of: project, in: &edit)
    }
    try ErasedTasks.add(tasks.map(\.id), at: edit.now, in: edit.db)
  }

  // Leaves tasks out of a project's history for good, though the other phone may still write one with them, not having
  // heard that they are gone.
  private func leaveOut(
    _ tasks: Set<UUID>,
    of project: HeldTask,
    in edit: inout RecordEdit
  ) {
    for task in tasks { edit.remove(.task, project.id, .checklist, item: task) }
    guard var history = project.writtenHistory, tasks.contains(where: history.contains) else {
      return
    }
    history.remove(tasks)
    write(history, of: project.record, laterBy: 1, in: &edit)
  }

  // Leaves what this phone permanently deleted out of each history that it has heard of since, as when the other
  // person had moved a task into another project meanwhile. Only for a phone that has just heard all that the server
  // has, since one that it holds again by then is one that the server kept, which histories go on listing.
  func settleHistories() throws {
    let isSettled = try store.read { db in
      try !ErasedTasks.areHeld(in: db) && relisted(in: db).isEmpty
    }
    guard !isSettled else { return }
    try store.edit(byPerson: false) { edit in
      try ErasedTasks.dropHeld(in: edit.db)
      for (project, tasks) in try relisted(in: edit.db) { leaveOut(tasks, of: project, in: &edit) }
    }
  }

  // The projects whose histories list tasks that this phone permanently deleted, with those tasks.
  private func relisted(in db: Database) throws -> [(project: HeldTask, tasks: Set<UUID>)] {
    try ErasedTasks.written(in: db)
      .compactMap { id, tasks in
        guard let project = try fetchTask(id, in: db), let history = project.writtenHistory else {
          return nil
        }
        let listed = tasks.filter(history.contains)
        return listed.isEmpty ? nil : (project, listed)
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
              AND (held.id IS NULL AND task.list = ? OR held.deleted = 1 OR held.skipped = 1)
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

// The IDs of the tasks that this phone permanently deleted, by which it finds them in a history that it hears of later.
private enum ErasedTasks {
  // How long it keeps one at least, 180 days, by when the other person's phone has most likely synced.
  private static let life = 180 * 86_400_000

  static func add(_ tasks: [UUID], at now: Int, in db: Database) throws {
    try db.execute(sql: "DELETE FROM erasedTask WHERE erasedAt <= ?", arguments: [now - life])
    for task in tasks {
      try db.execute(
        sql: "INSERT OR REPLACE INTO erasedTask (id, erasedAt) VALUES (?, ?)",
        arguments: [task.uuidString, now]
      )
    }
  }

  // Whether this phone holds any of them again.
  static func areHeld(in db: Database) throws -> Bool {
    try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM erasedTask JOIN task USING (id))")
      ?? false
  }

  static func dropHeld(in db: Database) throws {
    try db.execute(sql: "DELETE FROM erasedTask WHERE id IN (SELECT id FROM task)")
  }

  // Those that each project's history has the IDs of as the record holds it, by project. The history can leave one out
  // all the same.
  static func written(in db: Database) throws -> [UUID: Set<UUID>] {
    let rows = try Row.fetchAll(
      db,
      sql: """
        SELECT task.id AS project, erasedTask.id AS erased
          FROM task JOIN erasedTask ON instr(task.itemHistory, erasedTask.id) > 0
          WHERE task.isProject
        """
    )
    var tasks: [UUID: Set<UUID>] = [:]
    for row in rows {
      guard let project = UUID(uuidString: row["project"]),
        let erased = UUID(uuidString: row["erased"])
      else { continue }
      tasks[project, default: []].insert(erased)
    }
    return tasks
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
      // First, since it waits while there is anything to send, such as what the others write.
      try household.settleNext()
      try household.settleLeftovers()
      try household.settleHistories()
    } catch {
      reporter.report(.failure(error.reportedName))
    }
  }

  func photoMoved(_ report: PhotoReport) {}
}
