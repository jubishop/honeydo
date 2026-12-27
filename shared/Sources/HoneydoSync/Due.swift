import AppSync
import Foundation

// When a task is due, or when it starts: on a calendar date, the same one everywhere, or at one moment.
public enum Due: Hashable, Sendable {
  case day(Day)
  // Milliseconds since the Unix epoch.
  case time(Int)

  public init(at date: Date) {
    self = .time(date.milliseconds)
  }

  // What a task's `due` or `start` holds, or nil for no date.
  public init?(_ value: FieldValue) {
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

  public var value: FieldValue {
    switch self {
    case .day(let day): .string(day.text)
    case .time(let time): .integer(time)
    }
  }

  // The time in milliseconds since the Unix epoch, or nil for a date.
  public var time: Int? {
    guard case .time(let time) = self else { return nil }
    return time
  }

  public var isTime: Bool { time != nil }

  // The time, or the start of the date where the calendar is.
  public func date(in calendar: Calendar) -> Date {
    switch self {
    case .day(let day): day.start(in: calendar)
    case .time(let time): Date(milliseconds: time)
    }
  }

  // The date, or the one it is at the time where the calendar is.
  public func day(in calendar: Calendar) -> Day {
    switch self {
    case .day(let day): day
    case .time: Day(date(in: calendar), in: calendar)
    }
  }

  // Whether the time, or the start of the date, is still to come.
  public func isAhead(of now: Date, in calendar: Calendar) -> Bool { date(in: calendar) > now }

  // Whether the time, or the whole date, has passed.
  public func isOverdue(at now: Date, in calendar: Calendar) -> Bool {
    switch self {
    case .day(let day): day < Day(now, in: calendar)
    case .time: date(in: calendar) < now
    }
  }
}

extension Date {
  // As records hold a time, in milliseconds since the Unix epoch.
  public init(milliseconds: Int) {
    self.init(timeIntervalSince1970: Double(milliseconds) / 1000)
  }

  public var milliseconds: Int { Int(timeIntervalSince1970 * 1000) }
}
