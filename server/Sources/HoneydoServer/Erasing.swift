import AppSync
import AppSyncServer
import Foundation
import HoneydoSync
import SQLiteNIO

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
