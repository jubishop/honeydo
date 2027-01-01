import AppSync
import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync
import Testing

@testable import HoneydoKit

struct AppDatabaseTests {
  @Test func keepsWhatItSavesAcrossLaunches() throws {
    try withTemporaryDirectory { directory in
      // The app's folder for it doesn't exist on first launch.
      let location = directory.appending(path: "Database")
      do {
        let database = try AppDatabase(directory: location)
        try database.writer.write { db in
          try db.execute(sql: "CREATE TABLE probe (value TEXT NOT NULL)")
          try db.execute(sql: "INSERT INTO probe (value) VALUES (?)", arguments: ["saved"])
        }
      }
      let reopened = try AppDatabase(directory: location)
      let value = try reopened.writer.read { db in
        try String.fetchOne(db, sql: "SELECT value FROM probe")
      }
      #expect(value == "saved")
    }
  }

  // The builds before start dates, repeating tasks, the days that turns were moved from, what later turns
  // have in place of a moved one's dates, who completed a task, who deleted one, checklists, what was
  // checked off in past turns, projects, each person's own mark of what is private, templates, and Someday, whose
  // last migrations these are, kept their tasks without them, so the phone pulls them all again.
  @Test(
    arguments: [
      "personNames", "starts", "repeats", "movedTurns", "usualDates", "completers", "deleters",
      "checklists", "itemHistories", "projects", "ownMarks", "keptNexts",
    ]
  )
  func anUpdateBringsTheNewFieldsOfTasksThePhoneHeld(migration: String) throws {
    let queue = try DatabaseQueue()
    try AppDatabase.migrator.migrate(queue, upTo: migration)
    let task = RecordType("task", [.title: .mutable(.name(1...200)), .list: .mutable(.id)])
    let store = try PhoneStore(
      SyncDefinition(name: honeydo.name, members: honeydo.members, types: [task]),
      writer: queue,
      device: nil
    )
    try store.choose(Person.owner.id)
    try store.edit { edit in
      edit.write(task, UUID(), [.title: .string("Dishes"), .list: .id(Person.owner.id)])
    }
    #expect(try !store.isReconciling())

    let household = try Household(
      database: AppDatabase(writer: queue),
      device: nil,
      time: .fixed(noon),
      calendar: losAngeles
    )
    #expect(try household.open(.owner) == ["Dishes"])
    #expect(try household.store.isReconciling())
  }
}
