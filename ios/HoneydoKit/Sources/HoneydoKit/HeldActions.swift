import Foundation
import HoneydoSync

// A notification's button that the person pressed before the app could open its database.
struct HeldAction: Codable, Equatable {
  let action: NotificationAction
  // The task's ID.
  let task: UUID
  // A repeating task's turn.
  var turn: PushTurn?
  let time: Date
}

// The buttons that wait for the database, oldest first, in a file, since iOS may end the app before
// the phone is unlocked. The file names a task by its ID alone, so it goes without the protection
// that keeps the database unreadable until then.
struct HeldActions {
  private(set) var actions: [HeldAction] = []
  private let file: URL

  init(file: URL) { self.file = file }

  private var exists: Bool {
    FileManager.default.fileExists(atPath: file.path(percentEncoded: false))
  }

  // Reads what an earlier launch kept.
  mutating func load() throws {
    guard exists else { return }
    actions = try JSONDecoder().decode([HeldAction].self, from: Data(contentsOf: file))
  }

  // Keeps an action for as long as the app runs even when this throws.
  mutating func add(_ action: HeldAction) throws {
    actions.append(action)
    try JSONEncoder().encode(actions).write(to: file, options: [.atomic, .noFileProtection])
  }

  mutating func removeAll() throws {
    actions = []
    if exists { try FileManager.default.removeItem(at: file) }
  }
}
