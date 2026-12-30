import AppSync
import AppSyncServer
import Foundation
import HoneydoSync
import SQLiteNIO

extension Migration {
  // Since when, in milliseconds since the Unix epoch, nothing has used each template that nothing uses.
  static let unusedTemplateTable = Migration(
    """
    CREATE TABLE unused_templates (
      template TEXT PRIMARY KEY NOT NULL,
      since INTEGER NOT NULL
    ) WITHOUT ROWID
    """
  )
}

// What a phone asks to erase.
extension Transaction {
  // What goes of the records that a phone erased as one unit: each that someone deleted, and the tasks that went
  // with such a project. The rest stays: one that someone put back first, or moved out of the project.
  func erasable(_ request: ErasureRequest) async throws -> [SyncRecord] {
    let asked = Set(request.asked)
    var gone: Set<RecordKey> = []
    for record in request.records where record.isDeleted {
      let along =
        record.isProject
        ? try await records(record.type).filter { $0.wentWith(record) }.map(\.key) : []
      // Unless someone put the project back and deleted it again since, with a task that the phone hadn't heard
      // of. Nothing would show that or put it back without the project.
      if asked.isSuperset(of: along) { gone.formUnion([record.key] + along) }
    }
    return request.records.filter { gone.contains($0.key) }
  }

  // Drops what the server kept of an erased task, so that nobody is told of it and no badge counts it.
  func forget(_ task: SyncRecord) async throws {
    for table in ["notifications", "pushes", "due_tasks", "turns"] {
      try await execute("DELETE FROM \(table) WHERE task = ?", [.text(task.id.uuidString)])
    }
  }
}

// What the server erases by itself.
extension Transaction {
  // Erases what was deleted so long ago that nobody can put it back any more, nor can a phone still tell that
  // someone did in time. A backup that was restored can lack that someone did, so the phones get as long to tell
  // from then on.
  func eraseExpired(at now: Int) async throws {
    guard try await lastRestore() + Deletion.timeToHear <= now else { return }
    for type in [RecordType.task, .template] {
      let records = try await records(type)
      let named = Dictionary(grouping: records.filter { $0.projectID != nil }) { $0.projectID }
      var gone: Set<RecordKey> = []
      for record in records where record.staysUntil.map({ $0 <= now }) ?? false {
        let along = (named[record.id] ?? []).filter { $0.wentWith(record) }
        // An entry that was taken back though someone had changed a task of it is back as soon as a phone says so.
        if record.isTakenBack, !along.allSatisfy(\.isAsMade) { continue }
        gone.formUnion([record.key] + along.map(\.key))
      }
      try await erase(Array(gone))
    }
  }

  // Erases each template that nothing has used for a week, with a project's tasks. Until then, a phone without a
  // connection can still bring an entry of it, and nothing could use its ID again.
  func eraseUnusedTemplates(at now: Int) async throws {
    let templates = try await records(.template)
    var used: Set<UUID> = []
    var reached = try await records(.task).flatMap { [$0.templateID, $0.pick?.template] }
      .compactMap(\.self)
    let picks = Dictionary(uniqueKeysWithValues: templates.map { ($0.id, $0.pick?.template) })
    while let id = reached.popLast() {
      if used.insert(id).inserted, let next = picks[id] ?? nil { reached.append(next) }
    }
    let unused = templates.filter { !used.contains($0.projectID ?? $0.id) }
    var since: [UUID: Int] = [:]
    for row in try await execute("SELECT template, since FROM unused_templates") {
      guard let id = row.column("template")?.string.flatMap(UUID.init(uuidString:)),
        let time = row.column("since")?.integer
      else { throw NotificationError.unreadableRow }
      since[id] = time
    }
    try await execute("DELETE FROM unused_templates")
    var gone: [RecordKey] = []
    for template in unused {
      let start = since[template.id] ?? now
      if start + Deletion.timeToHear <= now {
        gone.append(template.key)
      } else {
        try await execute(
          "INSERT INTO unused_templates (template, since) VALUES (?, ?)",
          [.text(template.id.uuidString), .integer(start)]
        )
      }
    }
    try await erase(gone)
  }
}
