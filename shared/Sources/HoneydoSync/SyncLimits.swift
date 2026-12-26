import AppSync

// The limits of a task's own fields. The requests' are sync's.
extension SyncLimits {
  // Characters after trimming.
  public static let title = 1...200
  public static let note = 5_000
  // The most digits of a task's place in its list.
  public static let position = 100
}
