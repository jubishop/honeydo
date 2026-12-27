import Foundation

// What the app asks before it deletes a task, the same wherever someone deletes it.
public struct DeletionQuestion: Equatable, Sendable {
  public let title: String
  public let message: String
  // Whether it can delete the turn that a repeating task is on alone.
  public let offersTurn: Bool
}

extension Household {
  func deletion(of task: TaskItem) -> DeletionQuestion {
    let title = "Delete \u{201C}\(task.title)\u{201D}?"
    let days = DeletedTask.days
    // The other person never sees a private task, deleted or not.
    guard let day = nextDay(of: task) else {
      let who = task.isPrivate ? "You" : "Either of you"
      return DeletionQuestion(
        title: title,
        message: "\(who) can put it back for \(days) days.",
        offersTurn: false
      )
    }
    let who = task.isPrivate ? "you" : "either of you"
    return DeletionQuestion(
      title: title,
      message: "Deleting this one moves it to \(day). "
        + "If you delete all of them, \(who) can put them back for \(days) days.",
      offersTurn: true
    )
  }
}
