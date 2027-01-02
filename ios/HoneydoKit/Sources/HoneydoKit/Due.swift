import Foundation
import HoneydoSync

extension Due {
  // How rows read it: Today, Tomorrow, or Yesterday, else the date, with its year only when that
  // isn't the current one, then any time.
  func text(at now: Date, in calendar: Calendar) -> String {
    let day = day(in: calendar).text(at: now, in: calendar)
    guard isTime else { return day }
    return "\(day), \(date(in: calendar).clockTime(in: calendar))"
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

  // The same within a sentence, such as "today", "on Saturday", or "on January 9".
  func words(at now: Date, in calendar: Calendar) -> String {
    let today = Day(now, in: calendar)
    let style = Date.FormatStyle(calendar)
    let date = start(in: calendar)
    switch days(after: today) {
    case 0: return "today"
    case 1: return "tomorrow"
    case -1: return "yesterday"
    case 2..<7: return "on \(date.formatted(style.weekday(.wide)))"
    default:
      let text = style.month(.wide).day()
      return "on \(date.formatted(year == today.year ? text : text.year()))"
    }
  }
}

extension Date {
  // Such as "9:00 AM".
  func clockTime(in calendar: Calendar) -> String {
    formatted(Date.FormatStyle(calendar).hour().minute())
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
