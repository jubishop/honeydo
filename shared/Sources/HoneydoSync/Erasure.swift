import AppSync
import Foundation

// How long a task that someone deleted stays, in days of 24 hours, so that it ends at one moment on both
// people's phones.
public enum Deletion {
  // For how many either person can put it back.
  public static let days = 30
  // For how many more the server keeps it, so that one that a phone without a connection put back in time stays.
  public static let daysToHear = 7

  private static let day = 86_400_000

  // Those in milliseconds.
  fileprivate static let life = days * day
  public static let timeToHear = daysToHear * day
}

// What goes for good, once someone permanently deletes it or its time is up.
extension SyncRecord {
  // When nobody can put it back any more, in milliseconds since the Unix epoch, or nil unless it is gone from its
  // list.
  public var canRestoreUntil: Int? { deletedAt.map { $0 + Deletion.life } }

  // When the server erases it though nobody asked, or nil unless it is gone from its list.
  public var staysUntil: Int? { canRestoreUntil.map { $0 + Deletion.timeToHear } }

  private var deletedAt: Int? { isDeleted ? fields[.deleted]?.clock.time : nil }

  // Whether a task stays out of a hidden project that it names, on a list by itself. A visible one of the same
  // person's is hidden with it. The other person's phone hears of neither the project nor that anything became
  // of it.
  public func staysOut(of project: SyncRecord) -> Bool {
    let isOwn = assigner == nil && id(.list) == project.id(.list)
    return project.isPrivate && !isPrivate && !isOwn
  }

  // Whether a task went with a project that is gone, and so comes back with it or goes for good with it. One that
  // was moved out since, or that someone added meanwhile, did not.
  public func wentWith(_ project: SyncRecord) -> Bool {
    projectID == project.id && project.tasksDeletedAlong.contains(id) && !staysOut(of: project)
  }

  // The tasks that someone permanently deleted from a project, which its history leaves out. A project has no
  // checklist of its own, so that field keeps them, as items that were removed, which nothing brings back.
  public var erasedTasks: Set<UUID> {
    guard isProject, case .items(let items) = value(.checklist) else { return [] }
    return Set(items.filter(\.value.isRemoved).keys)
  }
}
