import Foundation

// What the app asks before it deletes a task, the same wherever someone deletes it.
public struct DeletionQuestion: Equatable, Sendable {
  public let title: String
  public let message: String
  // What the button that deletes it for good says.
  public let button: String
  // Whether it can delete the turn that a repeating task is on alone.
  public let offersTurn: Bool
}

extension Household {
  func deletion(of task: TaskItem) -> DeletionQuestion {
    let title = "Delete \u{201C}\(task.title)\u{201D}?"
    let days = DeletedTask.days
    // The other person never sees a private task, deleted or not.
    let who = task.isPrivate ? "you" : "either of you"
    guard let day = nextDay(of: task) else {
      let tasks =
        switch task.tasks.count {
        case 0: ""
        case 1: "Its task goes with it. "
        case let count: "Its \(count) tasks go with it. "
        }
      let what = task.tasks.isEmpty ? "it" : "them all"
      return DeletionQuestion(
        title: title,
        message: "\(tasks)\(who.prefix(1).uppercased())\(who.dropFirst()) can put \(what) back "
          + "for \(days) days.",
        button: task.isProject ? "Delete Project" : "Delete Task",
        offersTurn: false
      )
    }
    let tasks = task.tasks.isEmpty ? "" : " the tasks go with them, and"
    return DeletionQuestion(
      title: title,
      message: "Deleting this one moves it to \(day). "
        + "If you delete all of them,\(tasks) \(who) can put them back for \(days) days.",
      button: "Delete All",
      offersTurn: true
    )
  }
}
