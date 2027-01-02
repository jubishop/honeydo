import AppSyncPhone
import Foundation
import GRDB

// The phone's local database, which keeps the household's tasks so the app works offline. Its
// tables change only through migrations that `migrator` registers in order: once a build that ran a
// migration ships, that migration never changes.
public struct AppDatabase: Sendable {
  let writer: any DatabaseWriter

  // Opens the database in `directory`, creating the directory and the database as needed, and
  // migrates it to the current schema.
  public init(directory: URL) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let path = directory.appending(path: "Honeydo.sqlite").path(percentEncoded: false)
    try self.init(writer: DatabasePool(path: path))
  }

  init(writer: any DatabaseWriter) throws {
    try Self.migrator.migrate(writer)
    self.writer = writer
  }

  // Makes and changes every table. The shared sync code never migrates the database, but gives
  // helpers for the tables of the tasks and its own.
  static var migrator: DatabaseMigrator {
    var migrator = DatabaseMigrator()
    migrator.registerMigration("tasks") { db in
      try SyncTables.create(in: db)
      try SyncTables.addDevice(in: db)
      try SyncTables.createRecords(
        of: "task",
        [
          "title": .text, "note": .text, "list": .text, "assignedBy": .text, "private": .integer,
          "position": .text, "due": .dateOrTime, "photo": .text, "completedAt": .integer,
          "notifyWhenDue": .integer, "notifyAt": .integer, "notifyNow": .integer,
          "notifyWhenDone": .integer, "snoozedUntil": .integer, "deleted": .integer,
        ],
        in: db
      )
    }
    migrator.registerMigration("personNames") { db in
      // One row, once the server has told the names.
      try db.execute(
        sql: """
          CREATE TABLE personNames (
            id INTEGER PRIMARY KEY CHECK (id = 1),
            owner TEXT NOT NULL,
            second TEXT NOT NULL
          )
          """
      )
    }
    migrator.registerMigration("starts") { db in
      try SyncTables.addFields(
        ["start": .dateOrTime, "notifyWhenStarts": .integer],
        to: "task",
        in: db
      )
      // Builds before this one skipped both in the tasks they pulled.
      try SyncTables.reconcile(in: db)
    }
    migrator.registerMigration("repeats") { db in
      try SyncTables.addFields(["repeats": .text, "history": .text], to: "task", in: db)
      // Builds before this one skipped both in the tasks they pulled.
      try SyncTables.reconcile(in: db)
    }
    migrator.registerMigration("movedTurns") { db in
      try SyncTables.addFields(["movedFrom": .dateOrTime], to: "task", in: db)
      // Builds before this one skipped it in the tasks they pulled.
      try SyncTables.reconcile(in: db)
    }
    migrator.registerMigration("usualDates") { db in
      try SyncTables.addFields(["usual": .text], to: "task", in: db)
      // Builds before this one skipped it in the tasks they pulled.
      try SyncTables.reconcile(in: db)
    }
    migrator.registerMigration("completers") { db in
      try SyncTables.addFields(["completedBy": .text], to: "task", in: db)
      // Builds before this one skipped it in the tasks they pulled.
      try SyncTables.reconcile(in: db)
    }
    migrator.registerMigration("deleters") { db in
      try SyncTables.addFields(["deletedBy": .text], to: "task", in: db)
      // Builds before this one skipped it in the tasks they pulled.
      try SyncTables.reconcile(in: db)
    }
    migrator.registerMigration("checklists") { db in
      try SyncTables.addFields(["checklist": .text], to: "task", in: db)
      // Builds before this one skipped it in the tasks they pulled.
      try SyncTables.reconcile(in: db)
    }
    migrator.registerMigration("itemHistories") { db in
      try SyncTables.addFields(["itemHistory": .text], to: "task", in: db)
      // Builds before this one skipped it in the tasks they pulled.
      try SyncTables.reconcile(in: db)
    }
    migrator.registerMigration("projects") { db in
      try SyncTables.addFields(
        ["isProject": .integer, "project": .text, "turnChecks": .text, "deletedTasks": .text],
        to: "task",
        in: db
      )
      // Builds before this one skipped them in the tasks they pulled.
      try SyncTables.reconcile(in: db)
    }
    migrator.registerMigration("ownMarks") { db in
      try SyncTables.addFields(
        ["hiddenByOwner": .integer, "hiddenBySecond": .integer],
        to: "task",
        in: db
      )
      // Builds before this one skipped both in the tasks they pulled.
      try SyncTables.reconcile(in: db)
    }
    migrator.registerMigration("templates") { db in
      try SyncTables.createRecords(
        of: "template",
        [
          "title": .text, "note": .text, "list": .text, "assignedBy": .text, "private": .integer,
          "hiddenByOwner": .integer, "hiddenBySecond": .integer, "position": .text,
          "start": .text, "due": .text, "notifyAt": .text, "repeats": .text, "checklist": .text,
          "isProject": .integer, "project": .text, "photo": .text, "notifyWhenStarts": .integer,
          "notifyWhenDue": .integer, "notifyWhenDone": .integer, "deleted": .integer,
          "deletedBy": .text,
        ],
        in: db
      )
      try SyncTables.addFields(
        [
          "template": .text, "timesPutBack": .integer, "scheduled": .integer, "skipped": .integer,
          "takenBack": .integer,
        ],
        to: "task",
        in: db
      )
      // Builds before this one skipped the templates, and these fields, in what they pulled.
      try SyncTables.reconcile(in: db)
    }
    migrator.registerMigration("erasedTasks") { db in
      // Each task that this phone permanently deleted, and when, in milliseconds since the Unix epoch.
      try db.execute(
        sql: """
          CREATE TABLE erasedTask (
            id TEXT PRIMARY KEY NOT NULL,
            erasedAt INTEGER NOT NULL
          )
          """
      )
    }
    migrator.registerMigration("keptNexts") { db in
      // Each task that this phone permanently deleted, put back, or did again after that, until it hears whether the
      // server has the task still, and how often the task had been put back when it made the first entry that can
      // stay if not.
      try db.execute(
        sql: """
          CREATE TABLE keptNext (
            task TEXT PRIMARY KEY NOT NULL,
            timesPutBack INTEGER NOT NULL
          )
          """
      )
    }
    migrator.registerMigration("someday") { db in
      try SyncTables.addFields(["someday": .integer], to: "task", in: db)
      // Builds before this one skipped it in the tasks they pulled.
      try SyncTables.reconcile(in: db)
    }
    migrator.registerMigration("remindIntervals") { db in
      for table in ["task", "template"] {
        try SyncTables.addFields(["remindEvery": .text], to: table, in: db)
      }
      // Builds before this one skipped it in the tasks and templates they pulled.
      try SyncTables.reconcile(in: db)
    }
    return migrator
  }
}
