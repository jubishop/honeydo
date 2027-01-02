import Foundation
import HoneydoSync

extension RepeatRule {
  // Such as "1 week" or "3 years".
  private var interval: String { unit.count(every) }

  // What it comes to for a task on this turn, such as "Due every Tuesday and Friday." or "Due 3 years
  // after it's checked off. Starts 14 days before."
  func summary(of turn: Turn, in calendar: Calendar) -> String {
    let turn = usual(of: turn)
    let verb = turn.due == nil ? "Starts" : "Due"
    var text =
      switch basis {
      case .done: "\(verb) \(interval) after it's checked off."
      case .schedule(let days, _): "\(verb) \(text(days, in: calendar))."
      }
    if let start = turn.start, let due = turn.due {
      let days = due.day(in: calendar).days(after: start.day(in: calendar))
      text += days == 0 ? " Starts the same day." : " Starts \(Unit.day.count(days)) before."
    }
    return text
  }

  private func text(_ days: Days, in calendar: Calendar) -> String {
    let every = unit.every(every)
    switch days {
    case .any: return every
    case .week(let weekdays):
      let names = weekdays.sorted().map { calendar.weekdaySymbols[$0 - 1] }.inWords(calendar)
      return self.every == 1 ? "every \(names)" : "\(every) on \(names)"
    case .month(let numbers):
      let names = numbers.sorted()
        .map { $0 == Days.lastDay ? "the last day" : "the \(ordinal($0))" }
        .inWords(calendar)
      return self.every == 1 ? "on \(names) of every month" : "\(every) on \(names)"
    case .year(let dates):
      let names = dates.sorted().map { $0.text(.wide, in: calendar) }.inWords(calendar)
      return self.every == 1 ? "every \(names)" : "\(every) on \(names)"
    }
  }

  private func ordinal(_ number: Int) -> String {
    let ending =
      switch (number % 10, number / 10) {
      case (_, 1): "th"
      case (1, _): "st"
      case (2, _): "nd"
      case (3, _): "rd"
      default: "th"
      }
    return "\(number)\(ending)"
  }
}

// A unit of time by which something comes back.
public protocol IntervalUnit: Hashable, CaseIterable, RawRepresentable<String> {}

extension RepeatRule.Unit: IntervalUnit {}
extension RemindInterval.Unit: IntervalUnit {}

extension IntervalUnit {
  // So many of it, such as "1 week" or "3 years".
  public func count(_ number: Int) -> String { "\(number) \(name(for: number))" }

  // What so many of it are called, such as "week" or "years".
  public func name(for number: Int) -> String { number == 1 ? rawValue : rawValue + "s" }

  // Such as "every week" or "every 3 years".
  func every(_ number: Int) -> String { "every \(number == 1 ? rawValue : count(number))" }
}

extension RepeatRule.Missed {
  // As the form offers it.
  public var label: String {
    switch self {
    case .keep: "Keep it overdue"
    case .move: "Move to the new date"
    case .every: "Do every one"
    }
  }
}

extension YearDay {
  // The month and day, in a leap year, which has every one of them.
  func text(_ month: Date.FormatStyle.Symbol.Month, in calendar: Calendar) -> String {
    let day = Day("2000-\(self.month.padded(to: 2))-\(self.day.padded(to: 2))")
    guard let day else { preconditionFailure("No year has this date") }
    return day.start(in: calendar).formatted(Date.FormatStyle(calendar).month(month).day())
  }
}

extension [String] {
  // Such as "the 1st, the 15th, and the last day".
  func inWords(_ calendar: Calendar) -> String {
    formatted(.list(type: .and).locale(calendar.locale ?? .autoupdatingCurrent))
  }
}
