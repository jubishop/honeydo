import AppSync
import Foundation

// When a task is due, or when it starts: on a calendar date, the same one everywhere, or at one moment.
public enum Due: Hashable, Sendable {
  case day(Day)
  // Milliseconds since the Unix epoch.
  case time(Int)

  init(at date: Date) {
    self = .time(Int(date.timeIntervalSince1970 * 1000))
  }

  // What a task's `due` or `start` holds, or nil for no date.
  init?(_ value: FieldValue) {
    switch value {
    case .string(let text):
      guard let day = Day(text) else { return nil }
      self = .day(day)
    case .integer(let time):
      self = .time(time)
    default:
      return nil
    }
  }

  var value: FieldValue {
    switch self {
    case .day(let day): .string(day.text)
    case .time(let time): .integer(time)
    }
  }

  var isTime: Bool {
    switch self {
    case .day: false
    case .time: true
    }
  }

  // The time, or the start of the date where the calendar is.
  func date(in calendar: Calendar) -> Date {
    switch self {
    case .day(let day): day.start(in: calendar)
    case .time(let time): Date(timeIntervalSince1970: Double(time) / 1000)
    }
  }

  // Whether the time, or the start of the date, is still to come.
  func isAhead(of now: Date, in calendar: Calendar) -> Bool { date(in: calendar) > now }

  // Whether the time, or the whole date, has passed.
  func isOverdue(at now: Date, in calendar: Calendar) -> Bool {
    switch self {
    case .day(let day): day < Day(now, in: calendar)
    case .time: date(in: calendar) < now
    }
  }

  // Whether it comes sooner than another. A date comes after that day's times.
  func isSooner(than other: Due, in calendar: Calendar) -> Bool {
    let (mine, others) = (date(in: calendar), other.date(in: calendar))
    let (day, othersDay) = (calendar.startOfDay(for: mine), calendar.startOfDay(for: others))
    guard day == othersDay else { return day < othersDay }
    return isTime && (!other.isTime || mine < others)
  }

  // How rows read it: Today, Tomorrow, or Yesterday, else the date, with its year only when that
  // isn't the current one, then any time.
  func text(at now: Date, in calendar: Calendar) -> String {
    let date = date(in: calendar)
    let style = Date.FormatStyle(
      locale: calendar.locale ?? .autoupdatingCurrent,
      calendar: calendar,
      timeZone: calendar.timeZone
    )
    let day =
      switch Day(date, in: calendar).days(after: Day(now, in: calendar), in: calendar) {
      case 0: "Today"
      case 1: "Tomorrow"
      case -1: "Yesterday"
      default:
        if calendar.isDate(date, equalTo: now, toGranularity: .year) {
          date.formatted(style.weekday(.abbreviated).month(.abbreviated).day())
        } else {
          date.formatted(style.month(.abbreviated).day().year())
        }
      }
    return isTime ? "\(day), \(date.formatted(style.hour().minute()))" : day
  }
}

// A calendar date, such as "2026-12-25", as a task's `due` or `start` holds one.
public struct Day: Hashable, Sendable, Comparable {
  private let year: Int
  private let month: Int
  private let day: Int

  init?(_ text: String) {
    let parts = text.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    (year, month, day) = (parts[0], parts[1], parts[2])
  }

  // The date it is then where the calendar is.
  init(_ date: Date, in calendar: Calendar) {
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    guard let year = parts.year, let month = parts.month, let day = parts.day else {
      preconditionFailure("The calendar gives no year, month, or day")
    }
    (self.year, self.month, self.day) = (year, month, day)
  }

  var text: String {
    [year.padded(to: 4), month.padded(to: 2), day.padded(to: 2)].joined(separator: "-")
  }

  func start(in calendar: Calendar) -> Date {
    guard let start = calendar.date(from: parts()) else {
      preconditionFailure("The calendar has no \(text)")
    }
    return start
  }

  // How many days after another it is, from noon to noon, since a day can start late where the clocks
  // change at midnight.
  func days(after other: Day, in calendar: Calendar) -> Int? {
    calendar.dateComponents([.day], from: other.parts(hour: 12), to: parts(hour: 12)).day
  }

  private func parts(hour: Int? = nil) -> DateComponents {
    DateComponents(year: year, month: month, day: day, hour: hour)
  }

  public static func < (lhs: Day, rhs: Day) -> Bool {
    (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
  }
}

extension Int {
  // This many digits or more, with zeros in front.
  func padded(to length: Int) -> String {
    let text = String(self)
    return String(repeating: "0", count: Swift.max(0, length - text.count)) + text
  }
}

extension Calendar {
  // The calendar that dates in records follow, in the phone's own time zone, which the person may
  // carry to another while the app runs.
  public static var phone: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .autoupdatingCurrent
    calendar.locale = .autoupdatingCurrent
    return calendar
  }
}
