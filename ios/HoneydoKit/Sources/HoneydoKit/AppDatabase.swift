import Foundation
import GRDB

// The phone's local database, which keeps the household's tasks so the app works offline. The
// app's own tables change only through migrations that `migrator` registers in order: once a
// build that ran a migration ships, that migration never changes.
public struct AppDatabase: Sendable {
  let writer: any DatabaseWriter

  // Opens the database in `directory`, creating the directory and the database as needed, and
  // migrates it to the current schema.
  public init(directory: URL) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let path = directory.appending(path: "Honeydo.sqlite").path(percentEncoded: false)
    let pool = try DatabasePool(path: path)
    try Self.migrator.migrate(pool)
    writer = pool
  }

  // Covers only the app's own tables: the outbox, the sync state, and whatever else the shared
  // sync code stores belong to that code.
  private static var migrator: DatabaseMigrator {
    DatabaseMigrator()
  }
}
