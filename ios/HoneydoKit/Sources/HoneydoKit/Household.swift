import AppSync
import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync

// The household's lists on this phone: what the app reads from its database, and the person's edits
// to it. Each edit is one action, whose writes share one clock.
public struct Household: Sendable {
  public enum Failure: Error, Equatable, LocalizedError {
    case invalidTitle
    case invalidNote
    case invalidItem
    // The task was deleted, as by another phone, or never existed.
    case missing
    // The same of an item of its checklist.
    case missingItem
    // The project that a task was to go into was deleted or completed, or hides what the task can't.
    case missingProject
    // It has as many tasks as one can.
    case fullProject

    public var errorDescription: String? {
      switch self {
      case .invalidTitle: "That title is empty or too long."
      case .invalidNote: "That note is too long."
      case .invalidItem: "An item of that checklist is too long."
      case .missing: "That task is no longer there."
      case .missingItem: "That item is no longer there."
      case .missingProject: "That project is no longer there."
      case .fullProject: "That project has no room for another task."
      }
    }
  }

  // The tasks, and the edits to them that wait to sync.
  let store: PhoneStore
  // Where dates begin and end for this phone.
  let calendar: Calendar

  // `device` is what `UIDevice.current.identifierForVendor` gives, by which the phone tells that its
  // database came from another phone's backup and needs an ID of its own.
  public init(
    database: AppDatabase,
    device: UUID?,
    time: TimeSource,
    calendar: Calendar = .phone
  ) throws {
    store = try PhoneStore(honeydo, writer: database.writer, device: device, time: time)
    self.calendar = calendar
  }

  // The time by the phone, which tests can fix.
  var now: Date { store.time.now() }

  // Who uses this phone, or nil before anyone chooses.
  static func person(_ db: Database) throws -> Person? {
    try SyncState.fetch(db)?.member.flatMap(Person.init(id:))
  }

  // Sets who uses this phone, at first launch.
  func choose(_ person: Person) throws {
    try store.choose(person.id)
  }

  // Keeps the server's latest answer to what the two people are called.
  func keep(_ names: PersonNames) throws {
    try store.writer.write { db in
      if try PersonNames.fetch(db) != names { try names.save(db) }
    }
  }
}
