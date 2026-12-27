import Foundation
import HoneydoSync

extension Due {
  // Whether it comes sooner than another. A date comes after that day's times.
  func isSooner(than other: Due, in calendar: Calendar) -> Bool {
    let (day, othersDay) = (day(in: calendar), other.day(in: calendar))
    guard day == othersDay else { return day < othersDay }
    return isTime && (!other.isTime || date(in: calendar) < other.date(in: calendar))
  }

  // How rows read it: Today, Tomorrow, or Yesterday, else the date, with its year only when that
  // isn't the current one, then any time.
  func text(at now: Date, in calendar: Calendar) -> String {
    let day = day(in: calendar).text(at: now, in: calendar)
    guard isTime else { return day }
    return "\(day), \(date(in: calendar).formatted(Date.FormatStyle(calendar).hour().minute()))"
  }
}

extension Day {
  func text(at now: Date, in calendar: Calendar) -> String {
    let today = Day(now, in: calendar)
    let style = Date.FormatStyle(calendar)
    switch days(after: today) {
    case 0: return "Today"
    case 1: return "Tomorrow"
    case -1: return "Yesterday"
    default:
      let date = start(in: calendar)
      return year == today.year
        ? date.formatted(style.weekday(.abbreviated).month(.abbreviated).day())
        : date.formatted(style.month(.abbreviated).day().year())
    }
  }
}

extension Date.FormatStyle {
  // Text in the calendar's language and time zone.
  init(_ calendar: Calendar) {
    self.init(
      locale: calendar.locale ?? .autoupdatingCurrent,
      calendar: calendar,
      timeZone: calendar.timeZone
    )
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
