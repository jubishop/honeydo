import Foundation
import HoneydoSync

// How the task repeats, as the form shows and sets it.
extension TaskFormModel {
  public enum Repeats: Hashable, Sendable, CaseIterable {
    case never
    case onSchedule
    case afterDone

    public var label: String {
      switch self {
      case .never: "Never"
      case .onSchedule: "On a schedule"
      case .afterDone: "After it's done"
      }
    }
  }

  // The ways that the form offers. A template would start another repeat with each entry if it had one.
  public var repeatChoices: [Repeats] { isTemplate ? [.never, .afterDone] : Repeats.allCases }

  // Turning it on for a task with no date gives it a due date, which the repeat sets from then on.
  public var repeats: Repeats {
    get {
      switch draft.repeats?.basis {
      case nil: .never
      case .schedule: .onSchedule
      case .done: .afterDone
      }
    }
    set {
      guard newValue != repeats else { return }
      leftRules[repeats] = draft.repeats
      if repeats == .onSchedule { leftTurn = draft.turn }
      if repeats == .afterDone { leftPick = draft.picked }
      draft.picked = newValue == .afterDone ? leftPick : nil
      guard newValue != .never else {
        draft.repeats = nil
        return
      }
      followPick()
      if let rule = leftRules[newValue] {
        draft.repeats = rule
        // Dates chosen meanwhile are changes to the turn that the schedule gave.
        if newValue == .onSchedule { draft.turn = rule.changed(leftTurn, to: draft.turn) }
        return
      }
      draft.repeats = RepeatRule(
        every: 1,
        newValue == .onSchedule ? .schedule(days(in: .week), missed: .keep) : .done(.week),
        zone: draft.repeats?.zone ?? household.calendar.timeZone.identifier
      )
    }
  }

  // Gives a task that comes back by itself the date that it needs, and takes that away again once it schedules
  // another.
  private func followPick() {
    if draft.picked == nil {
      guard draft.turn.date == nil else { return }
      hasDueDate = true
      dueForRepeat = draft.due
    } else if let due = dueForRepeat, draft.due == due {
      draft.due = nil
      dueForRepeat = nil
    }
  }

  func dateRemoved() {
    chosenDay = nil
    guard draft.turn.date == nil, draft.picked == nil else { return }
    draft.repeats = nil
    // The next date it gets sets the days again.
    (leftRules, leftPick) = ([:], nil)
  }

  // How many days, weeks, months, or years lie between turns.
  public var repeatEvery: Int {
    get { draft.repeats?.every ?? 1 }
    set { draft.repeats?.every = newValue }
  }

  // A schedule of another unit falls on the task's date at first.
  public var repeatUnit: RepeatRule.Unit {
    get { draft.repeats?.unit ?? .week }
    set {
      guard newValue != repeatUnit, let rule = draft.repeats else { return }
      switch rule.basis {
      case .done: draft.repeats?.basis = .done(newValue)
      case .schedule: repeatDays = days(in: newValue)
      }
    }
  }

  public var missed: RepeatRule.Missed {
    get {
      guard case .schedule(_, let missed) = draft.repeats?.basis else { return .keep }
      return missed
    }
    set {
      let days = repeatDays
      draft.repeats?.basis = .schedule(days, missed: newValue)
    }
  }

  // The days a schedule falls on. Picking them moves the task to the first on or after the date that
  // the person chose for it.
  public private(set) var repeatDays: RepeatRule.Days {
    get {
      guard case .schedule(let days, _) = draft.repeats?.basis else { return .any }
      return days
    }
    set {
      guard var rule = draft.repeats, let day = chosenDay ?? rule.day(of: draft.turn) else {
        return
      }
      rule.basis = .schedule(newValue, missed: missed)
      draft.repeats = rule
      var turn = rule.moved(draft.turn, to: rule.firstDay(from: day))
      // The usual dates can have a first time for "Until it's done", which is off for this turn.
      if !remindsUntilDone, draft.notifyAt == nil { turn.notifyAt = nil }
      draft.turn = turn
      chosenDay = day
    }
  }

  // The task's own date, as the first day of a schedule.
  private func days(in unit: RepeatRule.Unit) -> RepeatRule.Days {
    let day =
      chosenDay ?? draft.turn.date?.day(in: household.calendar)
      ?? Day(household.now, in: household.calendar)
    switch unit {
    case .day: return .any
    case .week: return .week([day.weekday])
    case .month: return .month([day.day])
    case .year: return .year([YearDay(day)])
    }
  }

  // The days of the week, from Sunday, as the form offers them.
  public var weekdays: [Weekday] {
    let calendar = household.calendar
    return zip(calendar.veryShortStandaloneWeekdaySymbols, calendar.standaloneWeekdaySymbols)
      .enumerated()
      .map { index, names in Weekday(id: index + 1, letter: names.0, name: names.1) }
  }

  public struct Weekday: Identifiable, Sendable {
    // 1 for Sunday through 7 for Saturday.
    public let id: Int
    public let letter: String
    public let name: String
  }

  public func isPicked(weekday: Int) -> Bool {
    guard case .week(let days) = repeatDays else { return false }
    return days.contains(weekday)
  }

  // Picks a weekday, 1 for Sunday, or takes it back unless it is the only one.
  public func toggle(weekday: Int) {
    guard case .week(let days) = repeatDays else { return }
    toggle(weekday, among: days) { .week($0) }
  }

  public func isPicked(monthDay: Int) -> Bool {
    guard case .month(let days) = repeatDays else { return false }
    return days.contains(monthDay)
  }

  // The same for a day of the month, or `RepeatRule.Days.lastDay`.
  public func toggle(monthDay: Int) {
    guard case .month(let days) = repeatDays else { return }
    toggle(monthDay, among: days) { .month($0) }
  }

  private func toggle(
    _ day: Int,
    among days: Set<Int>,
    _ make: (Set<Int>) -> RepeatRule.Days
  ) {
    let toggled = days.symmetricDifference([day])
    if !toggled.isEmpty { repeatDays = make(toggled) }
  }

  // A schedule's dates of the year, in order.
  public var yearDays: [YearDay] {
    guard case .year(let dates) = repeatDays else { return [] }
    return dates.sorted()
  }

  // Such as "Apr 15".
  public func label(of date: YearDay) -> String { date.text(.abbreviated, in: household.calendar) }

  public func remove(_ date: YearDay) {
    guard case .year(let dates) = repeatDays, dates.count > 1 else { return }
    repeatDays = .year(dates.subtracting([date]))
  }

  // Where the calendar that adds a date of the year opens: on one of the schedule's, so that any other
  // can be picked.
  public var yearDate: Date {
    let day =
      draft.turn.date?.day(in: household.calendar) ?? Day(household.now, in: household.calendar)
    return (draft.repeats?.firstDay(from: day) ?? day).start(in: household.calendar)
  }

  public func add(yearDate date: Date) {
    guard case .year(let dates) = repeatDays else { return }
    repeatDays = .year(dates.union([YearDay(Day(date, in: household.calendar))]))
  }

  // What the rule comes to, such as "Due every Tuesday and Friday.", or nil for a task that doesn't
  // repeat.
  public var repeatSummary: String? {
    guard draft.pick == nil, !isTemplate else { return scheduleSummary }
    return draft.repeats?.summary(of: draft.turn(over: original), in: household.calendar)
  }

  // Has it schedule another task, by the ID of that one's template, or itself for nil.
  public func pick(_ template: UUID?) {
    draft.picked = template
    followPick()
  }
}
