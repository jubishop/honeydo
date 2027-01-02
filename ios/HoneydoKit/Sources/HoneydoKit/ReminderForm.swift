import Foundation
import HoneydoSync

// When the task reminds whoever's list it is on, as the form shows and sets it.
extension TaskFormModel {
  // Whom the task's reminders notify, as the form heads them.
  public var notifyLabel: String {
    draft.list == viewer.person ? "Notify" : "Notify \(viewer.names[draft.list])"
  }

  // Whether to go on reminding them until it is done, every day at first.
  public var remindsUntilDone: Bool {
    get { draft.remindEvery != nil }
    set {
      guard newValue != remindsUntilDone else { return }
      guard newValue else {
        (draft.remindEvery, draft.notifyAt) = (nil, nil)
        return
      }
      // It begins with an older build's other time, if that is still ahead and no date has one.
      if let time = draft.notifyAt, draft.remindsOnDate || time <= household.now.milliseconds {
        draft.notifyAt = nil
      }
      draft.remindEvery = RemindInterval(
        every: 1,
        .day,
        zone: household.calendar.timeZone.identifier
      )
    }
  }

  // The first reminder is that of the last date with one or, while there is none, at a time of its own.
  func followDates(from last: TaskDraft) {
    guard remindsUntilDone else { return }
    guard draft.remindsOnDate else {
      if draft.notifyAt == nil { draft.notifyAt = firstTime }
      return
    }
    // Another list has reminders of its own, from before any change to the dates meanwhile, and picking days goes
    // by the usual dates, which can have a time that this turn didn't. One that an older build set stays.
    if draft.notifyAt != nil,
      draft.list != last.list || !last.remindsOnDate || last.notifyAt == nil
    {
      draft.notifyAt = nil
    }
  }

  // Whether the form asks for the time of the first reminder.
  public var hasFirstTime: Bool { remindsUntilDone && !draft.remindsOnDate }

  // What that is at first: the next hour or, for a template, the morning of its day.
  private var firstTime: Int {
    let (now, calendar) = (household.now, household.calendar)
    let time =
      isTemplate
      ? suggestedTime(on: Day.that.start(in: calendar))
      : calendar.dateInterval(of: .hour, for: now)?.end ?? now
    return time.milliseconds
  }

  // The time of the first reminder, as its picker shows and sets it.
  public var notifyTime: Date {
    get { draft.notifyAt.map(Date.init(milliseconds:)) ?? household.now }
    set { draft.notifyAt = newValue.milliseconds }
  }

  // Such as "Today at 6:00 PM".
  public var notifyTimeLabel: String {
    let (now, calendar) = (household.now, household.calendar)
    let day = Day(notifyTime, in: calendar).text(at: now, in: calendar)
    return "\(day) at \(notifyTime.clockTime(in: calendar))"
  }

  // The first time the picker offers. One that has passed would notify nobody, so only the task's
  // own can be earlier than now. A template's is at a time of a day to come.
  public var earliestNotifyTime: Date {
    isTemplate ? .distantPast : min(household.now, notifyTime)
  }

  public var remindEvery: Int {
    get { draft.remindEvery?.every ?? 1 }
    set { draft.remindEvery?.every = newValue }
  }

  public var remindUnit: RemindInterval.Unit {
    get { draft.remindEvery?.unit ?? .day }
    set { draft.remindEvery?.unit = newValue }
  }

  // What the reminders come to, such as "Reminds Sam on Saturday at 9:00 AM, when it's due, then every 2
  // hours until it's done. It pauses from 10:00 PM to 8:00 AM." Nil for none to come.
  public var reminderSummary: String? {
    guard !isUndated, task?.isCompleted != true else { return nil }
    var times: [(time: Int, text: String)] = []
    func add(_ time: Int?, _ reason: String = "") {
      guard let time, isTemplate || time > household.now.milliseconds else { return }
      times.append((time, words(for: Date(milliseconds: time)) + reason))
    }
    if draft.notifyWhenStarts { add(draft.start?.time, ", when it starts") }
    if draft.notifyWhenDue { add(draft.due?.time, ", when it's due") }
    add(draft.notifyAt)
    times.sort { $0.time < $1.time }
    var text = times.map(\.text).joined(separator: ", and ")
    if let interval = draft.remindEvery {
      text +=
        "\(text.isEmpty ? "" : ", then ")\(interval.unit.every(interval.every)) until it's done"
    }
    guard !text.isEmpty else { return nil }
    let name = draft.list == viewer.person ? "you" : viewer.names[draft.list]
    return "Reminds \(name) \(text)." + (draft.remindEvery?.pauses == true ? " \(pause)" : "")
  }

  // Such as "on Saturday at 9:00 AM", or for a template, "2 days after that day at 9:00 AM".
  private func words(for time: Date) -> String {
    let calendar = household.calendar
    let day = Day(time, in: calendar)
    var words = day.words(at: household.now, in: calendar)
    if isTemplate {
      let days = day.days(after: .that)
      words = days == 0 ? "that day" : "\(label(ofDays: days)) that day"
    }
    return "\(words) at \(time.clockTime(in: calendar))"
  }

  private var pause: String {
    let calendar = household.calendar
    func text(_ hour: Int) -> String {
      let day = Day(household.now, in: calendar)
      return Offset(days: 0, minute: hour * 60).due(from: day, in: calendar).date(in: calendar)
        .clockTime(in: calendar)
    }
    return
      "It pauses from \(text(RemindInterval.pause.from)) to \(text(RemindInterval.pause.until))."
  }
}
