import AppSync
import Foundation

// How often a task reminds its person again, after the last of its other reminders, until it is done.
public struct RemindInterval: Hashable, Sendable {
  // Hours, and each of a repeating task's units.
  public enum Unit: String, Hashable, Sendable, CaseIterable {
    case hour
    case day
    case week
    case month
    case year
  }

  public static let everyLimits = RepeatRule.everyLimits
  // The hours of the clock at which an interval of less than a day begins and ends its pause overnight.
  public static let pause = (from: 22, until: 8)

  // How many of its unit lie between reminders.
  public var every: Int
  public var unit: Unit
  // The time zone it was set in, such as "America/Los_Angeles", where one of days or more keeps its clock
  // time.
  public let zone: String

  public init(every: Int, _ unit: Unit, zone: String) {
    self.every = every
    self.unit = unit
    self.zone = zone
  }

  // Whether it pauses overnight.
  public var pauses: Bool { unit == .hour && every < 24 }

  // Where it was set.
  public var calendar: Calendar { .inZone(zone) }
}

// When its reminders come, in milliseconds since the Unix epoch.
extension RemindInterval {
  private static let hour = 3_600_000

  // The last of those that follow a first reminder to come by a time, or nil before any has, and the next
  // after it. The pause is that of someone where `local` is.
  public func repeats(
    around time: Int,
    from first: Int,
    in local: Calendar
  ) -> (last: Int?, next: Int) {
    switch unit {
    case .hour where pauses: pausing(around: time, from: first, in: local)
    case .hour: stepping(around: time, from: first)
    case .day: counting(.day, around: time, from: first)
    case .week: counting(.week, around: time, from: first)
    case .month: counting(.month, around: time, from: first)
    case .year: counting(.year, around: time, from: first)
    }
  }

  private func stepping(around time: Int, from first: Int) -> (last: Int?, next: Int) {
    let step = every * Self.hour
    let count = max(0, time - first) / step
    return (count == 0 ? nil : first + count * step, first + (count + 1) * step)
  }

  // Each keeps the clock time of the first, on a day counted from its own, so a short month moves only
  // the one that falls in it.
  private func counting(
    _ unit: RepeatRule.Unit,
    around time: Int,
    from first: Int
  ) -> (last: Int?, next: Int) {
    let calendar = calendar
    let start = Day(Date(milliseconds: first), in: calendar)
    func at(_ count: Int) -> Int {
      calendar.adding(days: start.adding(count * every, unit).days(after: start), to: first)
    }
    let day = Day(Date(milliseconds: max(time, first)), in: calendar)
    let months = (day.year - start.year) * 12 + day.month - start.month
    var count =
      switch unit {
      case .day: day.days(after: start) / every
      case .week: day.days(after: start) / (7 * every)
      case .month: months / every
      case .year: months / (12 * every)
      }
    // The one on that day, or in that month, can still be to come.
    while count > 0, at(count) > time { count -= 1 }
    return (count == 0 ? nil : at(count), at(count + 1))
  }

  // One that would come overnight waits for the morning, from which the interval counts on.
  private func pausing(
    around time: Int,
    from first: Int,
    in local: Calendar
  ) -> (last: Int?, next: Int) {
    let step = every * Self.hour
    var (last, next) = (nil as Int?, first + step)
    while true {
      let isHeld = Self.isPaused(at: next, in: local)
      if isHeld { next = Self.morning(from: next, in: local) }
      if next > time { return (last, next) }
      // Every night holds one of less than 12 hours, so each day from that morning on goes like the next. A
      // longer one can pass over a night.
      if isHeld, every < 12 { break }
      (last, next) = (next, next + step)
    }
    var day = Day(Date(milliseconds: time), in: local)
    if Self.time(Self.pause.until, on: day, in: local) > time { day = day.adding(days: -1) }
    let morning = Self.time(Self.pause.until, on: day, in: local)
    let most = (Self.time(Self.pause.from, on: day, in: local) - morning - 1) / step
    let count = (time - morning) / step
    return count < most
      ? (morning + count * step, morning + (count + 1) * step)
      : (
        morning + most * step, Self.time(Self.pause.until, on: day.adding(days: 1), in: local)
      )
  }

  private static func isPaused(at time: Int, in local: Calendar) -> Bool {
    let hour = local.component(.hour, from: Date(milliseconds: time))
    return hour >= pause.from || hour < pause.until
  }

  // The end of the pause that a time falls in.
  private static func morning(from time: Int, in local: Calendar) -> Int {
    let day = Day(Date(milliseconds: time), in: local)
    let morning = Self.time(pause.until, on: day, in: local)
    return morning > time ? morning : Self.time(pause.until, on: day.adding(days: 1), in: local)
  }

  // When the clock shows an hour on a day.
  private static func time(_ hour: Int, on day: Day, in local: Calendar) -> Int {
    guard let time = Offset(days: 0, minute: hour * 60).due(from: day, in: local).time else {
      preconditionFailure("An hour is a time")
    }
    return time
  }
}

// How a record holds it.
extension RemindInterval {
  // Nil for null, and for what isn't an interval.
  public init?(_ value: FieldValue) {
    guard case .object(let members) = value, case .integer(let every)? = members["every"],
      Self.everyLimits.contains(every), case .string(let name)? = members["unit"],
      let unit = Unit(rawValue: name), case .string(let zone)? = members["zone"],
      RepeatRule.zoneLimits.contains(zone.count)
    else { return nil }
    self.init(every: every, unit, zone: zone)
  }

  public var value: FieldValue {
    .object(["every": .integer(every), "unit": .string(unit.rawValue), "zone": .string(zone)])
  }
}

extension SyncRecord {
  // How often it reminds again until it is done. In a project, it has no reminders to begin from.
  public var remindInterval: RemindInterval? {
    projectID == nil ? RemindInterval(value(.remindEvery)) : nil
  }
}
