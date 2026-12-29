import Foundation

// What the app asks before it deletes a task, the same wherever someone deletes it.
public struct DeletionQuestion: Equatable, Sendable {
  public let title: String
  public let message: String
  // What the button that deletes it says.
  public let button: String
}

extension Household {
  func deletion(of task: TaskItem) -> DeletionQuestion {
    let next = task.hasNext ? "No more will come. " : ""
    let tasks =
      switch task.tasks.count {
      case 0: ""
      case 1: "Its task goes with it. "
      case let count: "Its \(count) tasks go with it. "
      }
    // The other person never sees a private task, deleted or not.
    let who = task.isPrivate ? "You" : "Either of you"
    let what = task.tasks.isEmpty ? "it" : "them all"
    return DeletionQuestion(
      title: "Delete \u{201C}\(task.title)\u{201D}?",
      message: "\(next)\(tasks)\(who) can put \(what) back for \(DeletedTask.days) days.",
      button: task.isProject ? "Delete Project" : "Delete Task"
    )
  }
}
