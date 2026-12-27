import Foundation

// A calendar date, such as "2026-12-25", as a task's `due` or `start` holds one.
public struct Day: Hashable, Sendable, Comparable, Codable {
  // The calendar that counts days, where each has 24 hours.
  private static let counting: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar
  }()

  public let year: Int
  public let month: Int
  public let day: Int

  // Nil for text that isn't a date's.
  public init?(_ text: String) {
    let parts = text.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3, (1...12).contains(parts[1]),
      (1...Self.length(of: parts[1], in: parts[0])).contains(parts[2])
    else { return nil }
    self.init(year: parts[0], month: parts[1], day: parts[2])
    guard self.text == text else { return nil }
  }

  // The date it is then where the calendar is.
  public init(_ date: Date, in calendar: Calendar) {
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    guard let year = parts.year, let month = parts.month, let day = parts.day else {
      preconditionFailure("The calendar gives no year, month, or day")
    }
    self.init(year: year, month: month, day: day)
  }

  init(year: Int, month: Int, day: Int) {
    (self.year, self.month, self.day) = (year, month, day)
  }

  public var text: String {
    [year.padded(to: 4), month.padded(to: 2), day.padded(to: 2)].joined(separator: "-")
  }

  // 1 for Sunday through 7 for Saturday.
  public var weekday: Int { Self.counting.component(.weekday, from: start(in: Self.counting)) }

  public func start(in calendar: Calendar) -> Date {
    guard let start = calendar.date(from: DateComponents(year: year, month: month, day: day))
    else { preconditionFailure("The calendar has no \(text)") }
    return start
  }

  // How many days after another it is.
  public func days(after other: Day) -> Int {
    let time = start(in: Self.counting).timeIntervalSince(other.start(in: Self.counting))
    return Int(time / 86_400)
  }

  public func adding(days: Int) -> Day {
    Day(start(in: Self.counting).addingTimeInterval(Double(days) * 86_400), in: Self.counting)
  }

  // The same day of a month this many later, or its last one when it lacks that.
  public func adding(months: Int) -> Day {
    let (year, month) = Self.month(months, after: (year, month))
    return Day(year: year, month: month, day: min(day, Self.length(of: month, in: year)))
  }

  static func month(_ count: Int, after start: (year: Int, month: Int)) -> (year: Int, month: Int) {
    let months = start.year * 12 + start.month - 1 + count
    return (months / 12, months % 12 + 1)
  }

  // How many days a month has.
  static func length(of month: Int, in year: Int) -> Int {
    let next = Self.month(1, after: (year, month))
    return Day(year: next.year, month: next.month, day: 1)
      .days(after: Day(year: year, month: month, day: 1))
  }

  public static func < (lhs: Day, rhs: Day) -> Bool {
    (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
  }
}

extension Int {
  // This many digits or more, with zeros in front.
  public func padded(to length: Int) -> String {
    let text = String(self)
    return String(repeating: "0", count: Swift.max(0, length - text.count)) + text
  }
}
