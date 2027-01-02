import AppSync
import AppSyncPhone
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

// When the form has a task remind whoever's list it is on, and what saving that writes.
@MainActor
struct ReminderFormTests {
  // Every Friday.
  private let weekly = RepeatRule(
    every: 1,
    .schedule(.week([6]), missed: .keep),
    zone: losAngeles.timeZone.identifier
  )

  private func form(
    _ household: Household,
    _ task: TaskItem? = nil,
    on list: Person = .owner
  ) -> TaskFormModel {
    TaskFormModel(
      household: household,
      viewer: Viewer(person: .owner, names: testNames),
      task: task,
      list: list
    ) {}
  }

  // A time that has passed would notify nobody, so the picker offers none but the one the task has.
  @Test func beginsEveryDayFromTheNextHour() throws {
    try withHousehold { household, time in
      time.advance(by: 90)
      let form = form(household)
      #expect(!form.remindsUntilDone && !form.hasFirstTime)
      form.remindsUntilDone = true
      #expect(form.hasFirstTime && form.remindEvery == 1 && form.remindUnit == .day)
      #expect(form.draft.notifyAt == milliseconds(noon + hour))
      #expect(form.earliestNotifyTime == noon + 90)
      form.notifyTime += 24 * hour
      #expect(form.draft.notifyAt == milliseconds(noon + 25 * hour))
      form.notifyTime = noon - hour
      #expect(form.earliestNotifyTime == noon - hour)
      form.remindEvery = 2
      form.remindUnit = .hour
      #expect(form.draft.remindEvery == everyTwoHours)
      form.remindsUntilDone = false
      #expect(!form.hasChanges)
    }
  }

  // The first is that of a date while either has one, whichever way the form comes to that.
  @Test func asksForTheFirstTimeOnlyWithoutADates() throws {
    try withHousehold { household, _ in
      let form = form(household)
      form.remindsUntilDone = true
      form.hasDueDate = true
      #expect(form.hasFirstTime)
      form.hasDueTime = true
      #expect(form.draft.notifyWhenDue && !form.hasFirstTime && form.draft.notifyAt == nil)
      form.hasStartDate = true
      form.hasStartTime = true
      form.draft.notifyWhenStarts = true
      form.draft.notifyWhenDue = false
      #expect(!form.hasFirstTime && form.draft.notifyAt == nil)
      form.hasStartDate = false
      #expect(form.hasFirstTime && form.draft.notifyAt == milliseconds(noon + hour))

      // Turned on with a date's, it asks for none.
      form.remindsUntilDone = false
      form.draft.notifyWhenDue = true
      form.remindsUntilDone = true
      #expect(!form.hasFirstTime && form.draft.notifyAt == nil)
    }
  }

  // An older build's other time is where it begins, unless that has passed.
  @Test(arguments: [1, -1])
  func beginsWithAnOlderBuildsTime(hours: Double) throws {
    try withHousehold { household, _ in
      try household.receive(
        "Dishes",
        [
          .list: .id(Person.owner.id), .position: .string("1000000000000000001"),
          .notifyAt: .integer(milliseconds(noon + hours * hour * 3)),
        ]
      )
      let form = form(household, try household.task("Dishes"))
      #expect(!form.remindsUntilDone && !form.hasFirstTime)
      form.remindsUntilDone = true
      #expect(form.draft.notifyAt == milliseconds(noon + (hours > 0 ? 3 * hour : hour)))
    }
  }

  // Assigning a task back starts with its switches off, and choosing the person's own list again
  // brings back what they were.
  @Test func eachListOfAReturnedTaskKeepsItsSwitches() throws {
    try withHousehold { household, _ in
      try household.receiveAssigned(
        "Cake",
        [
          .due: .integer(milliseconds(noon + hour)), .notifyWhenDue: .bool(true),
          .remindEvery: everyTwoHours.value,
        ]
      )
      let form = form(household, try household.task("Cake"))
      #expect(form.notifyLabel == "Notify")
      #expect(form.remindsUntilDone && !form.hasFirstTime)
      form.draft.list = .second
      #expect(form.assigns)
      #expect(form.notifyLabel == "Notify Sam")
      #expect(!form.draft.notifyWhenDue && !form.remindsUntilDone)
      form.remindsUntilDone = true
      form.notifyTime += hour
      form.draft.list = .owner
      #expect(form.draft.notifyWhenDue && form.draft.notifyAt == nil)
      #expect(form.draft.remindEvery == everyTwoHours)
      form.draft.list = .second
      #expect(!form.draft.notifyWhenDue && form.remindUnit == .day)
      #expect(form.draft.notifyAt == milliseconds(noon + 2 * hour))
      form.remindsUntilDone = false
      form.draft.list = .owner
      #expect(!form.hasChanges)
    }
  }

  // A due time is the same on both lists, so giving the task one, or taking it away, on one list says what the
  // other's reminders begin with too.
  @Test func eachListOfAReturnedTaskBeginsWithWhatItHas() throws {
    try withHousehold { household, _ in
      try household.receiveAssigned(
        "Cake",
        [
          .due: .integer(milliseconds(noon + hour)), .notifyWhenDue: .bool(true),
          .remindEvery: everyTwoHours.value,
        ]
      )
      let form = form(household, try household.task("Cake"))
      form.draft.list = .second
      form.hasDueTime = false
      form.draft.list = .owner
      #expect(form.hasFirstTime && form.draft.notifyAt == milliseconds(noon + hour))
      form.notifyTime += hour
      form.draft.list = .second
      form.draft.list = .owner
      #expect(form.draft.notifyAt == milliseconds(noon + 2 * hour))

      form.draft.list = .second
      form.hasDueTime = true
      form.draft.list = .owner
      #expect(!form.hasFirstTime && form.draft.notifyAt == nil)
    }
  }

  // A time set along with another day is for that turn alone, so picking days, which goes by the usual dates, finds
  // none.
  @Test func pickingDaysKeepsATimeToBegin() throws {
    try withHousehold { household, _ in
      try household.add("Trash", due: day("2026-12-25"))
      try household.edit("Trash") { $0.repeats = weekly }
      var opened = form(household, try household.task("Trash"))
      opened.dueDate += 24 * hour
      opened.remindsUntilDone = true
      opened.save()
      opened = form(household, try household.task("Trash"))
      opened.toggle(weekday: 3)
      #expect(opened.hasFirstTime && opened.draft.notifyAt == milliseconds(noon + hour))
    }
  }

  // A turn that someone moved and gave a due time has no time of its own, though later ones do. Assigning the
  // task back turns it off too.
  @Test(arguments: [false, true])
  func turningItOffIsForLaterTurnsToo(byAssigning: Bool) throws {
    try withHousehold { household, _ in
      try household.receiveAssigned("Trash", [.due: .string("2026-12-25")])
      try household.edit("Trash") {
        ($0.repeats, $0.remindEvery) = (weekly, everyTwoHours)
        $0.notifyAt = milliseconds(noon + hour)
      }
      var opened = form(household, try household.task("Trash"))
      opened.dueDate += 24 * hour
      opened.hasDueTime = true
      opened.save()
      opened = form(household, try household.task("Trash"))
      #expect(opened.remindsUntilDone && opened.draft.notifyAt == nil)
      let saved = form(household, try household.task("Trash"))
      for form in [opened, saved] {
        if byAssigning { form.draft.list = .second } else { form.remindsUntilDone = false }
      }
      opened.toggle(weekday: 3)
      #expect(!opened.remindsUntilDone && opened.draft.notifyAt == nil)
      saved.save()
      try household.setCompleted(household.task("Trash").id, true)
      let next = try household.task("Trash")
      #expect(try next.due == day("2027-01-01") && next.notifyAt == nil)
    }
  }

  struct Summary: Sendable, CustomTestStringConvertible {
    let testDescription: String
    var list = Person.second
    let change: @Sendable (inout TaskDraft) -> Void
    let summary: String?
  }

  nonisolated private static let summaries: [Summary] = [
    Summary(testDescription: "nothing", change: { _ in }, summary: nil),
    Summary(
      testDescription: "only when it's due",
      change: { $0.due = Due(at: noon + 21 * hour) },
      summary: "Reminds Sam tomorrow at 9:00 AM, when it's due."
    ),
    Summary(
      testDescription: "a due time, then every 2 hours",
      change: { ($0.due, $0.remindEvery) = (Due(at: noon + 69 * hour), everyTwoHours) },
      summary: """
        Reminds Sam on Monday at 9:00 AM, when it's due, then every 2 hours until it's done. \
        It pauses from 10:00 PM to 8:00 AM.
        """
    ),
    Summary(
      testDescription: "a time of its own, on one's own list",
      list: .owner,
      change: {
        $0.notifyAt = milliseconds(noon + 6 * hour)
        $0.remindEvery = RemindInterval(every: 1, .day, zone: losAngeles.timeZone.identifier)
      },
      summary: "Reminds you today at 6:00 PM, then every day until it's done."
    ),
    Summary(
      testDescription: "a start and a due time in another year",
      change: {
        ($0.due, $0.start) = (Due(at: noon + 15 * 24 * hour), Due(at: noon + 6 * 24 * hour))
        $0.notifyWhenStarts = true
        $0.remindEvery = RemindInterval(every: 2, .week, zone: losAngeles.timeZone.identifier)
      },
      summary: """
        Reminds Sam on Thursday at 12:00 PM, when it starts, and on January 9, 2027 at 12:00 PM, \
        when it's due, then every 2 weeks until it's done.
        """
    ),
    Summary(
      testDescription: "overdue, whose own time has passed",
      change: { ($0.due, $0.remindEvery) = (Due(at: noon - hour), everyTwoHours) },
      summary: """
        Reminds Sam every 2 hours until it's done. It pauses from 10:00 PM to 8:00 AM.
        """
    ),
    Summary(
      testDescription: "overdue, and never again",
      change: { $0.due = Due(at: noon - hour) },
      summary: nil
    ),
    Summary(
      testDescription: "in Someday",
      change: { ($0.due, $0.isSomeday) = (Due(at: noon + hour), true) },
      summary: nil
    ),
  ]

  @Test(arguments: summaries)
  func saysWhatWillCome(summary: Summary) throws {
    try withHousehold { household, _ in
      let form = form(household, on: summary.list)
      summary.change(&form.draft)
      #expect(form.reminderSummary?.replacing("\u{202F}", with: " ") == summary.summary)
    }
  }

  @Test func namesTheFirstTime() throws {
    try withHousehold { household, _ in
      let form = form(household)
      form.remindsUntilDone = true
      for (hours, label) in [
        (1.0, "Today at 1:00 PM"), (21, "Tomorrow at 9:00 AM"), (69, "Mon, Dec 28 at 9:00 AM"),
      ] {
        form.notifyTime = noon + hours * hour
        #expect(form.notifyTimeLabel.replacing("\u{202F}", with: " ") == label)
      }
    }
  }

  // Each is written alone, and a change to how often leaves a snooze as it was.
  @Test func savesEachChangeAlone() throws {
    try withHousehold { household, _ in
      try household.add("Dishes", due: Due(at: noon + hour))
      var opened = form(household, try household.task("Dishes"))
      opened.remindsUntilDone = true
      opened.save()
      #expect(try household.record("Dishes").latestFields == [.remindEvery])
      opened = form(household, try household.task("Dishes"))
      opened.remindUnit = .hour
      opened.remindEvery = 2
      opened.save()
      let record = try household.record("Dishes")
      #expect(record.latestFields == [.remindEvery] && record.remindInterval == everyTwoHours)

      // With the due time's own switch off, it begins at a time of its own.
      opened = form(household, try household.task("Dishes"))
      opened.draft.notifyWhenDue = false
      opened.save()
      #expect(
        try household.record("Dishes").latestFields == [
          .notifyWhenDue, .notifyAt, .snoozedUntil,
        ]
      )
      opened = form(household, try household.task("Dishes"))
      opened.remindsUntilDone = false
      opened.save()
      let off = try household.record("Dishes")
      #expect(off.latestFields == [.remindEvery, .notifyAt, .snoozedUntil])
      #expect(off.remindInterval == nil && off.integer(.notifyAt) == nil)
    }
  }

  @Test func savesItForANewTask() throws {
    try withHousehold { household, _ in
      let form = form(household, on: .second)
      form.draft.title = "Dishes"
      form.remindsUntilDone = true
      form.save()
      let record = try household.record("Dishes")
      #expect(record.integer(.notifyAt) == milliseconds(noon + hour))
      #expect(record.remindInterval?.unit == .day)
    }
  }

  // One phone turned it on while another took the due time away. The form shows it off, and it stays so once
  // the task has a time again.
  @Test func oneWithNothingToBeginFromIsOff() throws {
    try withHousehold { household, _ in
      try household.receiveAssigned("Dishes", [.remindEvery: everyTwoHours.value])
      #expect(try household.task("Dishes").canWaitForSomeday)
      var opened = form(household, try household.task("Dishes"))
      #expect(!opened.remindsUntilDone && !opened.hasChanges)
      opened.draft.note = "With the good soap"
      opened.save()
      #expect(try household.record("Dishes").latestFields == [.note])
      opened = form(household, try household.task("Dishes"))
      opened.hasDueDate = true
      opened.hasDueTime = true
      opened.save()
      #expect(try household.record("Dishes").remindInterval == nil)
    }
  }

  // Another person's change that came while the form was open stays.
  @Test func leavesWhatAnotherPhoneTurnedOn() throws {
    try withHousehold { household, time in
      try household.add("Dishes", due: Due(at: noon + hour))
      let opened = form(household, try household.task("Dishes"))
      time.advance(by: 60)
      let id = try household.task("Dishes").id
      let clock = SyncClock(time: milliseconds(household.now), counter: 0, phone: UUID())
      try household.store.receive([
        SyncRecord(
          type: .task,
          id: id,
          fields: [.remindEvery: SyncField(everyTwoHours.value, clock: clock)]
        )
      ])
      time.advance(by: 60)
      opened.dueDate += hour
      opened.save()
      #expect(try household.record("Dishes").remindInterval == everyTwoHours)
    }
  }

  // It counts from the day that the wait ends.
  @Test func saysWhenATemplatesEntriesRemind() throws {
    try withHousehold { household, _ in
      try household.add("Bathroom", due: day("2026-12-25"))
      try household.add("Kitchen")
      try household.schedule("Bathroom", after: "Kitchen")
      let form = form(household, try household.template("Bathroom"))
      form.remindsUntilDone = true
      form.remindUnit = .hour
      @MainActor func summary() -> String? {
        form.reminderSummary?.replacing("\u{202F}", with: " ")
      }
      let pause = "It pauses from 10:00 PM to 8:00 AM."
      #expect(
        summary() == "Reminds you that day at 9:00 AM, then every hour until it's done. \(pause)"
      )
      form.notifyDays = -1
      #expect(
        summary() == """
          Reminds you 1 day before that day at 9:00 AM, then every hour until it's done. \(pause)
          """
      )
      form.hasDueTime = true
      #expect(!form.hasFirstTime)
      form.save()
      let saved = try household.template("Bathroom")
      #expect(saved.remindEvery?.unit == .hour && saved.notifyAt == nil && saved.notifyWhenDue)
    }
  }
}
