import AppSync
import Foundation

// How a task repeats. Its dates are worked out in the time zone it was set in, so both phones and the
// server agree on them, and a clock time stays the same when daylight saving time changes.
public struct RepeatRule: Hashable, Sendable {
  public enum Unit: String, Hashable, Sendable, CaseIterable {
    case day
    case week
    case month
    case year
  }

  // The days that a schedule falls on, one or more in each of its weeks, months, or years. One that a
  // month lacks falls on its last day, once.
  public enum Days: Hashable, Sendable {
    // Every so many days, whichever they are.
    case any
    // 1 for Sunday through 7 for Saturday.
    case week(Set<Int>)
    // 1 through 31, or `lastDay`.
    case month(Set<Int>)
    case year(Set<YearDay>)

    // Later than any month's last, so it falls on that.
    public static let lastDay = 32
  }

  // What becomes of a turn that nobody did by the time of the next.
  public enum Missed: String, Hashable, Sendable, CaseIterable {
    // The task stays on it, overdue.
    case keep
    // The task moves to the next.
    case move
    // Both are to do, the oldest first.
    case every
  }

  public enum Basis: Hashable, Sendable {
    case schedule(Days, missed: Missed)
    // So long after the day it was last done.
    case done(Unit)
  }

  public static let everyLimits = 1...999
  // Characters of a time zone's name.
  static let zoneLimits = 1...100

  // How many of its unit lie between turns. A schedule does all of its days in one week, month, or
  // year before it passes over any.
  public var every: Int
  public var basis: Basis
  // The time zone it was set in, such as "America/Los_Angeles".
  public let zone: String

  public init(every: Int, _ basis: Basis, zone: String) {
    self.every = every
    self.basis = basis
    self.zone = zone
  }

  public var unit: Unit {
    switch basis {
    case .schedule(.any, _): .day
    case .schedule(.week, _): .week
    case .schedule(.month, _): .month
    case .schedule(.year, _): .year
    case .done(let unit): unit
    }
  }

  // The days of a schedule, or nil for a repeat that counts from when it was done.
  public var days: Days? {
    guard case .schedule(let days, _) = basis else { return nil }
    return days
  }

  private var calendar: Calendar { .inZone(zone) }
}

extension Calendar {
  // One that this phone or server doesn't know, as from a newer list of them, goes by UTC.
  static func inZone(_ zone: String) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone) ?? .gmt
    return calendar
  }

  // A time this many days later, at the same clock time, in milliseconds since the Unix epoch.
  func adding(days: Int, to time: Int) -> Int {
    // Whole seconds, which a date holds exactly.
    let date = Date(milliseconds: time - time % 1000)
    let clock = dateComponents([.hour, .minute, .second], from: date)
    let day = Day(date, in: self).adding(days: days)
    let parts = DateComponents(
      year: day.year,
      month: day.month,
      day: day.day,
      hour: clock.hour,
      minute: clock.minute,
      second: clock.second
    )
    guard let date = self.date(from: parts) else {
      preconditionFailure("The calendar has no \(day.text)")
    }
    return date.milliseconds + time % 1000
  }
}

extension Day {
  // The day this many of a unit later.
  func adding(_ count: Int, _ unit: RepeatRule.Unit) -> Day {
    switch unit {
    case .day: adding(days: count)
    case .week: adding(days: count * 7)
    case .month: adding(months: count)
    case .year: adding(months: count * 12)
    }
  }
}

// A date of every year, such as April 15.
public struct YearDay: Hashable, Sendable, Comparable {
  public let month: Int
  public let day: Int

  public init(_ day: Day) {
    (month, self.day) = (day.month, day.day)
  }

  fileprivate init?(_ text: String) {
    // February 29 falls on the 28th in years without it.
    guard let day = Day("2000-\(text)") else { return nil }
    self.init(day)
  }

  fileprivate var text: String { "\(month.padded(to: 2))-\(day.padded(to: 2))" }

  public static func < (lhs: YearDay, rhs: YearDay) -> Bool {
    (lhs.month, lhs.day) < (rhs.month, rhs.day)
  }
}

// Which date comes next, and which have passed.
extension RepeatRule {
  // A turn for as long as it is to do.
  public struct Stay: Hashable, Sendable {
    public let turn: Turn
    // The day of its date, by which a notification says which turn it is about.
    public let day: Day
    // When the turn starts, or the day it is due on does if it has no start date.
    public let begins: Date
    // When the next turn takes its place, or nil when it stays until it is done.
    public let ends: Date?
  }

  // The day of a turn's date, by which turns are told apart, or nil for a task that lost its dates.
  public func day(of turn: Turn) -> Day? { turn.date?.day(in: calendar) }

  // The turn to do once one is done at a time. `told` is the day of the turn that a notification was
  // about, when it was done from one.
  public func next(after turn: Turn, doneAt time: Date, from told: Day? = nil) -> Turn {
    let turn = current(turn, at: time)
    let today = Day(time, in: calendar)
    let last = day(of: turn) ?? today
    switch basis {
    case .schedule(let days, let missed):
      var next = day(in: days, after: turn, on: last)
      // A turn's reminder can come before its day, while a missed one is still the one to do. Done from
      // that, the task goes past both.
      let passed = last < today ? max(today, told ?? today) : today
      if missed != .every { while next <= passed { next = day(in: days, after: next) } }
      return moved(turn, to: next)
    case .done(let unit): return moved(turn, to: today.adding(every, unit))
    }
  }

  // The turn to do once one is skipped at a time: the same as once it is done then, or on its own day if
  // that is still ahead, so that skipping early passes over it too.
  public func next(skipping turn: Turn, at time: Date) -> Turn {
    guard let day = day(of: turn)?.start(in: calendar) else {
      return next(after: turn, doneAt: time)
    }
    return next(after: turn, doneAt: max(time, day))
  }

  // The turn that a task whose dates were last written for one has at a time.
  public func current(_ turn: Turn, at now: Date) -> Turn {
    guard case .schedule(_, missed: .move) = basis else { return turn }
    return stays(from: turn).first { $0.ends.map { $0 > now } ?? true }?.turn ?? turn
  }

  // The turns that nobody did and that made way for the next by a time, from the one that a task's dates
  // were last written for.
  public func missed(from turn: Turn, by now: Date) -> [Stay] {
    guard case .schedule(_, missed: .move) = basis else { return [] }
    return stays(from: turn).prefix { $0.ends.map { $0 <= now } ?? false }
  }

  // When the turn that a task is on at a time took over from the last of those, or nil without any.
  public func tookOver(from turn: Turn, at now: Date) -> Date? {
    missed(from: turn, by: now).last?.ends
  }

  // How many turns there are to do at a time.
  public func countToDo(from turn: Turn, at now: Date) -> Int {
    guard case .schedule(_, missed: .every) = basis else { return 1 }
    return max(1, stays(from: turn).prefix { $0.begins <= now }.count)
  }

  // When what `current` or `countToDo` says next changes, or nil when only an edit changes it.
  public func nextChange(from turn: Turn, after now: Date) -> Date? {
    guard case .schedule(_, let missed) = basis else { return nil }
    switch missed {
    case .keep: return nil
    case .move: return stays(from: turn).first { $0.ends.map { $0 > now } ?? true }?.ends
    case .every: return stays(from: turn).dropFirst().first { $0.begins > now }?.begins
    }
  }

  // The turns that come with no one doing any, from the one that a task's dates were last written for.
  // It never ends when each missed turn makes way for the next or adds to it.
  public func stays(from turn: Turn) -> some Sequence<Stay> {
    sequence(state: turn as Turn?) { state in
      guard let turn = state, let day = day(of: turn) else { return nil }
      state = nil
      var ends: Date?
      if case .schedule(let days, let missed) = basis, missed != .keep {
        let next = moved(turn, to: self.day(in: days, after: turn, on: day))
        if missed == .move {
          // One that is due only after the next starts is still the one to do until its day is over.
          let starts = begins(next)
          ends = starts > passes(turn) ? starts : day.adding(days: 1).start(in: calendar)
        }
        state = next
      }
      return Stay(turn: turn, day: day, begins: begins(turn), ends: ends)
    }
  }

  private func begins(_ turn: Turn) -> Date {
    if let start = turn.start { return start.date(in: calendar) }
    return day(of: turn)?.start(in: calendar) ?? .distantPast
  }

  // When a turn's date has passed: at its time, or once the day is over.
  private func passes(_ turn: Turn) -> Date {
    switch turn.date {
    case .day(let day): day.adding(days: 1).start(in: calendar)
    case .time(let time): Date(milliseconds: time)
    case nil: .distantPast
    }
  }

  // The first of a schedule's days after a turn on this day. One that was moved still counts from the
  // day that the schedule gave it, and the next comes after both.
  private func day(in days: Days, after turn: Turn, on day: Day) -> Day {
    var next = self.day(in: days, after: self.day(of: usual(of: turn)) ?? day)
    while next <= day { next = self.day(in: days, after: next) }
    return next
  }

  // The first of a schedule's days after another, in whose week, month, or year it counts from.
  private func day(in days: Days, after day: Day) -> Day {
    for count in [0, every] {
      if let next = self.days(days, count, after: day).filter({ $0 > day }).min() { return next }
    }
    preconditionFailure("The schedule has no days")
  }

  // Those in the week, month, or year this many after a day's.
  private func days(_ days: Days, _ count: Int, after day: Day) -> [Day] {
    switch days {
    case .any: return [day.adding(days: count)]
    case .week(let weekdays):
      let saturday = day.adding(days: count * 7 - day.weekday)
      return weekdays.map(saturday.adding(days:))
    case .month(let numbers):
      let (year, month) = Day.month(count, after: (day.year, day.month))
      let length = Day.length(of: month, in: year)
      return numbers.map { Day(year: year, month: month, day: min($0, length)) }
    case .year(let dates):
      let year = day.year + count
      return dates.map { date in
        let length = Day.length(of: date.month, in: year)
        return Day(year: year, month: date.month, day: min(date.day, length))
      }
    }
  }

  // The first of the schedule's days on or after another.
  public func firstDay(from day: Day) -> Day {
    guard case .schedule(let days, _) = basis, days != .any else { return day }
    if self.days(days, 0, after: day).contains(day) { return day }
    // The next week, month, or year always has one, however many the schedule passes over.
    var rule = self
    rule.every = 1
    return rule.day(in: days, after: day)
  }

  // A turn on another of the schedule's days. Its other dates keep the distance from that which they
  // usually have, and times their clock time.
  public func moved(_ turn: Turn, to day: Day) -> Turn {
    let turn = usual(of: turn)
    guard let last = self.day(of: turn) else { return Turn(due: .day(day)) }
    let days = day.days(after: last)
    return Turn(
      start: moved(turn.start, by: days),
      due: moved(turn.due, by: days),
      notifyAt: moved(turn.reminder, by: days)?.time
    )
  }

  // A date this many days later, at the same clock time.
  private func moved(_ date: Due?, by days: Int) -> Due? {
    switch date {
    case _ where days == 0: return date
    case nil: return nil
    case .day(let day): return .day(day.adding(days: days))
    case .time(let time): return .time(calendar.adding(days: days, to: time))
    }
  }
}

// What someone who changes a scheduled turn does to later ones.
extension RepeatRule {
  // The dates that a turn would have if nobody had moved it, from which later ones are worked out.
  public func usual(of turn: Turn) -> Turn {
    var usual = turn.datesAlone
    if let day = turn.movedFrom, let last = self.day(of: turn) {
      let date = moved(turn.date, by: day.days(after: last))
      if turn.due == nil { usual.start = date } else { usual.due = date }
    }
    usual.take(turn.usual)
    return usual
  }

  // A turn once someone gave it these dates. Another day moves that turn alone, as for a holiday, with
  // whatever else changed along with it. On its own, a time, a start, or a reminder changes for later
  // turns too.
  public func changed(_ turn: Turn, to dates: Turn) -> Turn {
    let (last, dates) = (turn.datesAlone, dates.datesAlone)
    guard last != dates else { return turn }
    var usual = usual(of: turn)
    guard self.days != nil, let day = day(of: dates), let lastDay = self.day(of: last),
      let usualDay = self.day(of: usual)
    else { return dates }
    // A due date that comes or goes changes which date the repeat sets.
    if (last.due == nil) != (dates.due == nil) {
      return self.turn(dates, usually: moved(dates, to: usualDay))
    }
    guard day == lastDay else { return self.turn(dates, usually: usual) }
    // Later turns take its new time, and with another day, its new distance from the date.
    func later(_ usual: Due?, from last: Due?, to date: Due?) -> Due? {
      guard let date, date != last else { return date == last ? usual : nil }
      let own = date.day(in: calendar)
      var target = usualDay.adding(days: own.days(after: day))
      if let usual, last?.day(in: calendar) == own { target = usual.day(in: calendar) }
      return moved(date, by: target.days(after: own))
    }
    usual = Turn(
      start: later(usual.start, from: last.start, to: dates.start),
      due: later(usual.due, from: last.due, to: dates.due),
      notifyAt: later(usual.reminder, from: last.reminder, to: dates.reminder)?.time
    )
    return self.turn(dates, usually: usual)
  }

  // A turn as the first of a schedule that begins on its day, when that is one of the schedule's.
  public func beginning(with turn: Turn) -> Turn {
    guard let day = day(of: turn), firstDay(from: day) == day else { return turn }
    return self.turn(turn.datesAlone, usually: moved(turn, to: day))
  }

  // A turn with these dates, for which later ones go on from others.
  private func turn(_ dates: Turn, usually usual: Turn) -> Turn {
    guard usual != dates else { return dates }
    var turn = dates
    if let day = day(of: usual), day != self.day(of: dates) { turn.movedFrom = day }
    turn.usual = usual.values.filter { Turn.dates.contains($0.key) }
    return turn
  }
}

extension Turn {
  // Without what later turns have in their place.
  fileprivate var datesAlone: Turn { Turn(start: start, due: due, notifyAt: notifyAt) }

  // The other time to notify, as the others are.
  fileprivate var reminder: Due? { notifyAt.map(Due.time) }
}

// How a task's record holds it.
extension RepeatRule {
  // Nil for null, and for what isn't a rule.
  public init?(_ value: FieldValue) {
    guard case .object(let members) = value, case .integer(let every)? = members["every"],
      Self.everyLimits.contains(every), let unit = Self.name(members["unit"]).flatMap(Unit.init),
      let zone = Self.name(members["zone"]), Self.zoneLimits.contains(zone.count)
    else { return nil }
    let basis: Basis
    switch Self.name(members["from"]) {
    case "done": basis = .done(unit)
    case "schedule":
      guard let missed = Self.name(members["missed"]).flatMap(Missed.init),
        let days = Days(members["days"], in: unit)
      else { return nil }
      basis = .schedule(days, missed: missed)
    default: return nil
    }
    self.init(every: every, basis, zone: zone)
  }

  public var value: FieldValue {
    var members: [String: JSONValue] = [
      "every": .integer(every), "unit": .string(unit.rawValue), "zone": .string(zone),
    ]
    switch basis {
    case .done: members["from"] = .string("done")
    case .schedule(let days, let missed):
      members["from"] = .string("schedule")
      members["missed"] = .string(missed.rawValue)
      members["days"] = days.json
    }
    return .object(members)
  }

  private static func name(_ json: JSONValue?) -> String? {
    guard case .string(let text) = json else { return nil }
    return text
  }
}

extension RepeatRule.Days {
  // Weekdays and days of the month as numbers, and dates of the year as "04-15". A schedule of days
  // has none.
  fileprivate init?(_ json: JSONValue?, in unit: RepeatRule.Unit) {
    guard unit != .day else {
      self = .any
      return
    }
    guard case .array(let items) = json, !items.isEmpty else { return nil }
    func numbers(_ limits: ClosedRange<Int>) -> Set<Int>? {
      var numbers: Set<Int> = []
      for item in items {
        guard case .integer(let number) = item, limits.contains(number) else { return nil }
        numbers.insert(number)
      }
      return numbers
    }
    switch unit {
    case .day: return nil
    case .week:
      guard let days = numbers(1...7) else { return nil }
      self = .week(days)
    case .month:
      guard let days = numbers(1...Self.lastDay) else { return nil }
      self = .month(days)
    case .year:
      var dates: Set<YearDay> = []
      for item in items {
        guard case .string(let text) = item, let date = YearDay(text) else { return nil }
        dates.insert(date)
      }
      self = .year(dates)
    }
  }

  fileprivate var json: JSONValue? {
    switch self {
    case .any: nil
    case .week(let days), .month(let days): .array(days.sorted().map(JSONValue.integer))
    case .year(let dates): .array(dates.sorted().map { .string($0.text) })
    }
  }
}
