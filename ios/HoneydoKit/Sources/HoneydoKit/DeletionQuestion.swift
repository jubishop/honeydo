import AppSync
import Foundation
import HoneydoSync

// What the app asks before it deletes a task, the same wherever someone deletes it.
public struct DeletionQuestion: Equatable, Sendable {
  public let title: String
  public let message: String
  // What the button that deletes it says.
  public let button: String
}

extension Household {
  func deletion(of task: TaskItem, in chains: Chains) -> DeletionQuestion {
    let others = task.isCompleted ? max(0, task.doneEntries - 1) : 0
    let tasks =
      switch task.tasks.count {
      case 0: ""
      case 1: "Its task goes with it."
      case let count: "Its \(count) tasks go with it."
      }
    let times =
      switch others {
      case 0: ""
      case 1: "The other time it was done goes with it."
      case let count: "The other \(count) times it was done go with it."
      }
    // The other person never sees a private task, deleted or not.
    let who = task.isPrivate ? "You" : "Either of you"
    let what = task.tasks.isEmpty && others == 0 ? "it" : "them all"
    let parts = whatComes(without: task, in: chains) + [tasks, times]
    let back = "\(who) can put \(what) back for \(DeletedTask.days) days."
    return DeletionQuestion(
      title: "Delete \u{201C}\(task.title)\u{201D}?",
      message: (parts.filter { !$0.isEmpty } + [back]).joined(separator: " "),
      button: task.isProject ? "Delete Project" : "Delete Task"
    )
  }

  // Whether another comes once a task is gone, and which templates end with it.
  private func whatComes(without task: TaskItem, in chains: Chains) -> [String] {
    guard task.project == nil, let entry = chains.entries[task.id] else {
      return task.repeats != nil ? ["No more will come."] : []
    }
    let left = chains.without(task.id)
    let next = left.arrivals(at: now, in: calendar)
      .first { $0.template == entry.record.templateID }
    var parts: [String] = []
    if let wait = next.flatMap(left.wait) {
      parts.append("Another one \(wait.isDue ? "is due" : "comes") \(wait.time).")
    } else if task.showsRepeat {
      parts.append("No more will come.")
    }
    let ending = chains.ending(by: left, changing: task.id, at: now, in: calendar)
    return parts + [templates(ending)].compactMap(\.self)
  }

  // What happens to these templates, such as "The template for Clean the bathroom goes with it.", or nil
  // without any.
  func templates(_ ending: [HeldTask], go how: String = "with it") -> String? {
    guard !ending.isEmpty else { return nil }
    let names = ending.map { $0.record.string(.title) }.inWords(calendar)
    return ending.count == 1
      ? "The template for \(names) goes \(how)." : "The templates for \(names) go \(how)."
  }
}
