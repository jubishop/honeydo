import AppSync

// The limits of a task's own fields. The requests' are sync's.
extension SyncLimits {
  // Characters after trimming.
  public static let title = 1...200
  public static let note = 5_000
  // The most digits of a task's place in its list, or of an item's in its checklist.
  public static let position = 100
  // Characters of a checklist's item, after trimming.
  public static let item = 1...200
  // The most items that a phone adds to a checklist. The server takes twice as many, since two phones
  // can each add these before either hears of the other's.
  public static let checklist = 100
  // The most tasks that a phone adds to a project. Two phones can each add these too, and a push still
  // takes the project with all of them.
  public static let projectTasks = 200
}
