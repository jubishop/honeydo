import AppSync

// Someday, which holds the tasks of a list that nobody has a plan for yet.
extension SyncRecord {
  // The fields that give a task a date, a repeat, or a time to notify, of which one in Someday has none.
  public static let timing: [FieldName] = [.start, .due, .repeats, .notifyAt, .snoozedUntil]

  // Whether it has any of them. In a project, they count for nothing.
  public var isTimed: Bool { projectID == nil && Self.timing.contains { value($0) != .null } }

  // Whether the task waits in Someday. Whatever gives it a date takes it out for good, even if someone put it
  // there without having heard of that, and so does a project. So once any of those went later than someone
  // put it there, it is on its list.
  public var isSomeday: Bool {
    guard bool(.someday), projectID == nil, !isTimed else { return false }
    var others: [FieldName] = [.start, .due, .repeats, .project]
    // Assigning a task sets its time to notify anew, which takes none away. `notifyNow` tells of that, since
    // hiding the task later writes `assignedBy` again.
    if fields[.notifyAt]?.clock != fields[.notifyNow]?.clock { others.append(.notifyAt) }
    return isAsNew(.someday, as: others)
  }
}
