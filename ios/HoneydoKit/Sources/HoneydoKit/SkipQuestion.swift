import Foundation
import HoneydoSync

// What the app asks before it skips a task, the same wherever someone skips it.
public struct SkipQuestion: Equatable, Sendable {
  public let title: String
  // When the next one comes.
  public internal(set) var message: String
  let task: UUID
  // The day of the turn it asks about, the only one that a yes skips, whatever the task is on by then.
  let turn: Day?
}

extension Household {
  // Nil for a task with no next one to go on to.
  func skipQuestion(for task: TaskItem) -> SkipQuestion? {
    guard task.hasNext, let rule = task.repeats else { return nil }
    // A form that has been open for days can have one that made way for this since.
    let turn = rule.current(task.turn, at: now)
    let next = rule.next(skipping: turn, at: now)
    guard let day = next.date?.day(in: calendar) else { return nil }
    // When each missed turn is to do, the next can be one of them.
    let isMissed = day < Day(now, in: calendar)
    let comes =
      switch (next.due, isMissed) {
      case (nil, false): "starts"
      case (nil, true): "started"
      case (_, false): "is due"
      case (_, true): "was due"
      }
    return SkipQuestion(
      title: "Skip \u{201C}\(task.title)\u{201D}?",
      message: "The next one \(comes) \(name(of: day)).",
      task: task.id,
      turn: rule.day(of: turn)
    )
  }

  // A day as a sentence goes on with it: "today", "tomorrow", or "yesterday", else the date, with its year
  // only when that is a year or more away.
  private func name(of day: Day) -> String {
    let days = abs(day.days(after: Day(now, in: calendar)))
    if days <= 1 { return day.text(at: now, in: calendar).lowercased() }
    let style = Date.FormatStyle(calendar).weekday(.abbreviated).month(.abbreviated).day()
    return day.start(in: calendar).formatted(days < 365 ? style : style.year())
  }
}
