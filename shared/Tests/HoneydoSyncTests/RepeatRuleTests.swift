import AppSync
import Foundation
import HoneydoSync
import Testing

private let losAngeles = "America/Los_Angeles"

private let calendar: Calendar = {
  var calendar = Calendar(identifier: .gregorian)
  guard let zone = TimeZone(identifier: losAngeles) else { fatalError("No \(losAngeles)") }
  calendar.timeZone = zone
  return calendar
}()

private func day(_ text: String) -> Day {
  guard let day = Day(text) else { fatalError("\(text) is not a date") }
  return day
}

// A clock time in Los Angeles, such as "2026-12-22 17:00".
private func time(_ text: String) -> Date {
  let parts = text.split(separator: " ")
  let clock = parts[1].split(separator: ":").compactMap { Int($0) }
  let start = day(String(parts[0])).start(in: calendar)
  guard let time = calendar.date(bySettingHour: clock[0], minute: clock[1], second: 0, of: start)
  else { fatalError("There is no \(text)") }
  return time
}

private func at(_ text: String) -> Due { Due(at: time(text)) }

private func on(_ text: String) -> Due { .day(day(text)) }

private func dates(_ texts: String...) -> RepeatRule.Days {
  .year(Set(texts.map { YearDay(day("2028-\($0)")) }))
}

private func schedule(
  _ days: RepeatRule.Days,
  every: Int = 1,
  _ missed: RepeatRule.Missed = .keep
) -> RepeatRule {
  RepeatRule(every: every, .schedule(days, missed: missed), zone: losAngeles)
}

private func afterDone(_ every: Int, _ unit: RepeatRule.Unit) -> RepeatRule {
  RepeatRule(every: every, .done(unit), zone: losAngeles)
}

// December 22, 2026 is a Tuesday.
private let tuesdays = RepeatRule.Days.week([3])

// Which date a repeating task goes to next, and which of its dates have passed.
struct RepeatRuleTests {
  // Each done on the day it was due, over and over.
  @Test(
    arguments: [
      (schedule(.any), ["2026-12-30", "2026-12-31", "2027-01-01"]),
      (schedule(.any, every: 45), ["2026-12-30", "2027-02-13", "2027-03-30"]),
      (schedule(tuesdays), ["2026-12-22", "2026-12-29", "2027-01-05"]),
      // Tuesdays and Fridays.
      (schedule(.week([3, 6])), ["2026-12-22", "2026-12-25", "2026-12-29", "2027-01-01"]),
      // Both days of one week, which begins on Sunday, then both of the week after next.
      (
        schedule(.week([1, 7]), every: 2),
        ["2026-12-20", "2026-12-26", "2027-01-03", "2027-01-09", "2027-01-17"]
      ),
      (schedule(.month([1, 15])), ["2026-12-15", "2027-01-01", "2027-01-15", "2027-02-01"]),
      (schedule(.month([15]), every: 5), ["2026-12-15", "2027-05-15", "2027-10-15", "2028-03-15"]),
      // The last day of months of each length, in a leap year too.
      (
        schedule(.month([RepeatRule.Days.lastDay])),
        ["2027-12-31", "2028-01-31", "2028-02-29", "2028-03-31", "2028-04-30"]
      ),
      // Days that a short month lacks fall on its last one, once.
      (
        schedule(.month([29, 30, 31, RepeatRule.Days.lastDay])),
        ["2027-01-29", "2027-01-30", "2027-01-31", "2027-02-28", "2027-03-29"]
      ),
      (
        schedule(dates("10-15", "04-15")), ["2026-04-15", "2026-10-15", "2027-04-15", "2027-10-15"]
      ),
      (
        schedule(dates("04-15", "10-15"), every: 3),
        ["2026-04-15", "2026-10-15", "2029-04-15", "2029-10-15"]
      ),
      (
        schedule(dates("02-29")),
        ["2027-02-28", "2028-02-29", "2029-02-28", "2030-02-28", "2031-02-28", "2032-02-29"]
      ),
      (
        schedule(dates("02-28", "02-29")), ["2027-02-28", "2028-02-28", "2028-02-29", "2029-02-28"]
      ),
      (afterDone(10, .day), ["2026-12-25", "2027-01-04", "2027-01-14"]),
      (afterDone(2, .week), ["2026-12-25", "2027-01-08", "2027-01-22"]),
      (afterDone(1, .month), ["2026-12-31", "2027-01-31", "2027-02-28", "2027-03-28"]),
      (afterDone(3, .year), ["2026-12-25", "2029-12-25", "2032-12-25"]),
      (afterDone(1, .year), ["2028-02-29", "2029-02-28"]),
    ] as [(RepeatRule, [String])]
  )
  func eachDateFollowsTheLast(rule: RepeatRule, dates: [String]) {
    var turn = Turn(due: on(dates[0]))
    for (date, next) in zip(dates, dates.dropFirst()) {
      turn = rule.next(after: turn, doneAt: time("\(date) 12:00"))
      #expect(turn == Turn(due: on(next)))
    }
  }

  // Trash due on Tuesday, December 22, and when it was done.
  @Test(
    arguments: [
      // Early, on the day, and just before the next.
      (.keep, "2026-12-21 09:00", "2026-12-29"), (.keep, "2026-12-22 23:59", "2026-12-29"),
      (.keep, "2026-12-28 23:59", "2026-12-29"),
      // The same day as the next one, and past several.
      (.keep, "2026-12-29 00:00", "2027-01-05"), (.keep, "2027-01-14 09:00", "2027-01-19"),
      (.move, "2026-12-21 09:00", "2026-12-29"), (.move, "2026-12-29 00:00", "2027-01-05"),
      (.move, "2027-01-14 09:00", "2027-01-19"),
      (.every, "2026-12-21 09:00", "2026-12-29"), (.every, "2026-12-29 09:00", "2026-12-29"),
      (.every, "2027-01-14 09:00", "2026-12-29"),
    ] as [(RepeatRule.Missed, String, String)]
  )
  func aScheduleGoesPastWhatWasMissed(missed: RepeatRule.Missed, done: String, next: String) {
    let rule = schedule(tuesdays, missed)
    #expect(rule.next(after: Turn(due: on("2026-12-22")), doneAt: time(done)).due == on(next))
  }

  // The same trash, done from the reminder of a turn whose day is still to come. One that was missed
  // goes with that turn, unless each is to do, but one that wasn't is done alone.
  @Test(
    arguments: [
      (.keep, "2026-12-28 20:00", "2027-01-05"), (.move, "2026-12-28 20:00", "2027-01-05"),
      (.every, "2026-12-28 20:00", "2026-12-29"),
      (.keep, "2026-12-22 20:00", "2026-12-29"), (.move, "2026-12-22 20:00", "2026-12-29"),
    ] as [(RepeatRule.Missed, String, String)]
  )
  func aReminderIsOfItsOwnTurn(missed: RepeatRule.Missed, done: String, next: String) {
    let turn = schedule(tuesdays, missed)
      .next(after: Turn(due: on("2026-12-22")), doneAt: time(done), from: day("2026-12-29"))
    #expect(turn.due == on(next))
  }

  // Early or late, it counts from the day it was done, and keeps the due time.
  @Test(arguments: ["2026-12-20 23:30", "2027-01-08 00:30"])
  func afterItsDoneCountsFromThatDay(done: String) {
    let turn = Turn(due: at("2026-12-25 17:00"))
    let next = afterDone(3, .year).next(after: turn, doneAt: time(done))
    let day = done.replacing("2026", with: "2029").replacing("2027", with: "2030").prefix(10)
    #expect(next == Turn(due: at("\(day) 17:00")))
  }

  // A turn of January 4, skipped before that, on the day, and after it. Only a wait that is skipped early
  // counts from another day than one that is done, for which it is that day.
  @Test(
    arguments: [
      (afterDone(3, .day), "2027-01-01 09:00", "2027-01-07"),
      (afterDone(3, .day), "2027-01-04 09:00", "2027-01-07"),
      (afterDone(3, .day), "2027-01-06 09:00", "2027-01-09"),
      (afterDone(1, .month), "2026-12-22 09:00", "2027-02-04"),
      (schedule(.week([2])), "2027-01-01 09:00", "2027-01-11"),
      (schedule(.week([2])), "2027-01-04 09:00", "2027-01-11"),
      (schedule(.week([2])), "2027-01-13 09:00", "2027-01-18"),
      (schedule(.week([2]), .move), "2027-01-01 09:00", "2027-01-11"),
      (schedule(.week([2]), .move), "2027-01-04 09:00", "2027-01-11"),
      (schedule(.week([2]), .move), "2027-01-13 09:00", "2027-01-18"),
      (schedule(.week([2]), .every), "2027-01-01 09:00", "2027-01-11"),
      (schedule(.week([2]), .every), "2027-01-04 09:00", "2027-01-11"),
      (schedule(.week([2]), .every), "2027-01-13 09:00", "2027-01-11"),
    ] as [(RepeatRule, String, String)]
  )
  func skippingPassesOverTheTurn(rule: RepeatRule, skipped: String, next: String) {
    func turn(_ date: String) -> Turn {
      Turn(start: .day(day(date).adding(days: -2)), due: at("\(date) 17:00"))
    }
    #expect(rule.next(skipping: turn("2027-01-04"), at: time(skipped)) == turn(next))
    // With no due date, the start is what the repeat sets.
    let start = rule.next(skipping: Turn(start: on("2027-01-04")), at: time(skipped))
    #expect(start == Turn(start: on(next)))
  }

  @Test func skippingWithNoDateAtAllGoesOnFromThatDay() {
    let next = afterDone(1, .week).next(skipping: Turn(), at: time("2026-12-25 12:00"))
    #expect(next == Turn(due: on("2027-01-01")))
  }

  // Someone did it on Monday evening where the rule was set, when it is Tuesday elsewhere.
  @Test func theDayIsTheOneWhereItWasSet() {
    let done = time("2026-12-28 22:00")
    let turn = Turn(due: on("2026-12-22"))
    #expect(schedule(tuesdays).next(after: turn, doneAt: done).due == on("2026-12-29"))
    let tokyo = RepeatRule(every: 1, .schedule(tuesdays, missed: .keep), zone: "Asia/Tokyo")
    #expect(tokyo.next(after: turn, doneAt: done).due == on("2027-01-05"))
  }

  // The start and the other time to notify keep their distance in days and their clock time, though
  // the clocks change on March 14, 2027 and November 7.
  @Test(arguments: [("2027-03-08", "2027-03-15"), ("2027-11-01", "2027-11-08")])
  func otherDatesKeepTheirDistanceAndTimesTheirClock(first: String, second: String) {
    func turn(_ day: String) -> Turn {
      let before = HoneydoSyncTests.day(day).adding(days: -3).text
      let after = HoneydoSyncTests.day(day).adding(days: 1).text
      return Turn(
        start: at("\(before) 08:30"),
        due: at("\(day) 17:00"),
        notifyAt: time("\(after) 07:15").milliseconds
      )
    }
    let next = schedule(.week([2])).next(after: turn(first), doneAt: time("\(first) 12:00"))
    #expect(next == turn(second))
  }

  // Trees due in 3 years start two weeks before.
  @Test func aStartDateKeepsItsDistance() {
    let turn = Turn(start: on("2026-12-11"), due: on("2026-12-25"))
    let next = afterDone(3, .year).next(after: turn, doneAt: time("2027-02-20 12:00"))
    #expect(next == Turn(start: on("2030-02-06"), due: on("2030-02-20")))
  }

  @Test func withNoDueDateItSetsTheStart() {
    let next = schedule(tuesdays)
      .next(after: Turn(start: on("2026-12-22")), doneAt: time("2026-12-22 12:00"))
    #expect(next == Turn(start: on("2026-12-29")))
  }

  // As when another phone took its dates away.
  @Test func withNoDateAtAllItGoesOnFromTheDayItWasDone() {
    let done = time("2026-12-25 12:00")
    #expect(schedule(tuesdays).next(after: Turn(), doneAt: done) == Turn(due: on("2026-12-29")))
    #expect(afterDone(1, .week).next(after: Turn(), doneAt: done) == Turn(due: on("2027-01-01")))
    let move = schedule(tuesdays, .move)
    #expect(move.current(Turn(), at: done) == Turn())
    #expect(move.nextChange(from: Turn(), after: done) == nil)
  }

  // A turn moved to another day and done then, whichever its schedule does with one that is missed.
  @Test(
    arguments: [
      // Trash of Tuesday, December 29: the day before, the week before, two days after, and past the
      // next one.
      (schedule(tuesdays), "2026-12-29", "2026-12-28", "2027-01-05"),
      (schedule(tuesdays), "2026-12-29", "2026-12-24", "2027-01-05"),
      (schedule(tuesdays), "2026-12-29", "2026-12-31", "2027-01-05"),
      (schedule(tuesdays), "2026-12-29", "2027-01-06", "2027-01-12"),
      // Every 2 weeks from Friday, December 25, into the next week, on its Friday too, and the week
      // before.
      (schedule(.week([6]), every: 2), "2026-12-25", "2026-12-24", "2027-01-08"),
      (schedule(.week([6]), every: 2), "2026-12-25", "2026-12-28", "2027-01-08"),
      (schedule(.week([6]), every: 2), "2026-12-25", "2027-01-01", "2027-01-08"),
      (schedule(.week([6]), every: 2), "2026-12-25", "2026-12-18", "2027-01-08"),
      // The other day of the same week is still to come.
      (schedule(.week([3, 6]), every: 2), "2026-12-22", "2026-12-20", "2026-12-25"),
      (schedule(.month([1]), every: 2), "2027-01-01", "2026-12-31", "2027-03-01"),
      (schedule(.month([RepeatRule.Days.lastDay])), "2026-12-31", "2027-01-02", "2027-01-31"),
      (schedule(dates("01-01"), every: 3), "2027-01-01", "2026-12-31", "2030-01-01"),
      (schedule(.any, every: 3), "2026-12-25", "2026-12-24", "2026-12-28"),
      (schedule(.any, every: 3), "2026-12-25", "2026-12-26", "2026-12-28"),
    ] as [(rule: RepeatRule, from: String, to: String, next: String)],
    RepeatRule.Missed.allCases
  )
  func aMovedTurnStandsForItsOwnDay(
    moved: (rule: RepeatRule, from: String, to: String, next: String),
    missed: RepeatRule.Missed
  ) throws {
    let days = try #require(moved.rule.days)
    let rule = schedule(days, every: moved.rule.every, missed)
    let turn = Turn(due: on(moved.to), movedFrom: day(moved.from))
    let next = Turn(due: on(moved.next))
    #expect(rule.next(after: turn, doneAt: time("\(moved.to) 12:00")) == next)
    // The same with nobody doing it.
    let begins = day(moved.next).start(in: calendar)
    #expect(rule.current(turn, at: begins - 1) == turn)
    #expect(rule.current(turn, at: begins) == (missed == .move ? next : turn))
    #expect(rule.countToDo(from: turn, at: begins - 1) == 1)
    #expect(rule.countToDo(from: turn, at: begins) == (missed == .every ? 2 : 1))
    let change = rule.nextChange(from: turn, after: time("\(moved.to) 12:00"))
    #expect(change == (missed == .keep ? nil : begins))
  }

  // Trash moved from Tuesday to Monday, and done on the Tuesday or later.
  @Test(
    arguments: [
      (.keep, "2026-12-29", "2027-01-05"), (.keep, "2027-01-05", "2027-01-12"),
      (.move, "2026-12-29", "2027-01-05"), (.move, "2027-01-05", "2027-01-12"),
      (.every, "2026-12-29", "2027-01-05"), (.every, "2027-01-05", "2027-01-05"),
    ] as [(RepeatRule.Missed, String, String)]
  )
  func aMovedTurnDoneLateGoesPastWhatWasMissed(
    missed: RepeatRule.Missed,
    done: String,
    next: String
  ) {
    let turn = Turn(due: on("2026-12-28"), movedFrom: day("2026-12-29"))
    let rule = schedule(tuesdays, missed)
    #expect(rule.next(after: turn, doneAt: time("\(done) 12:00")) == Turn(due: on(next)))
  }

  // Trash of Tuesday at 5:00 PM, moved to the day before, or to a later one than the next, which are the
  // same for later turns. Its start and reminder were left alone, or changed for that turn alone.
  @Test(arguments: ["2026-12-28 17:00", "2027-01-07 17:00"], RepeatRule.Missed.allCases)
  func aMovedTurnLeavesTheOtherDatesOfLaterOnes(to: String, missed: RepeatRule.Missed) {
    let rule = schedule(tuesdays, missed)
    func turn(_ sunday: String, _ monday: String, due: Due) -> Turn {
      Turn(start: on(sunday), due: due, notifyAt: time("\(monday) 12:00").milliseconds)
    }
    let usual = turn("2026-12-27", "2026-12-28", due: at("2026-12-29 17:00"))
    let alone = rule.changed(
      usual,
      to: Turn(start: usual.start, due: at(to), notifyAt: usual.notifyAt)
    )
    #expect(alone.movedFrom == day("2026-12-29"))
    let others = rule.changed(usual, to: Turn(due: on("2026-12-28"), notifyAt: usual.notifyAt))
    let done = time("\(to.prefix(10)) 12:00")
    let next =
      to < "2027"
      ? turn("2027-01-03", "2027-01-04", due: at("2027-01-05 17:00"))
      : turn("2027-01-10", "2027-01-11", due: at("2027-01-12 17:00"))
    #expect(rule.next(after: alone, doneAt: done) == next)
    for moved in [alone, others] {
      #expect(rule.usual(of: moved) == usual)
      let later = Array(rule.stays(from: moved).prefix(2).map(\.turn))
      #expect(later.first == moved)
      #expect(later.dropFirst().allSatisfy { rule.usual(of: $0) == $0 && $0.due?.isTime == true })
    }
  }

  // A due date that comes or goes is no move, and later turns do as the turn does then.
  @Test func aDueDateThatComesOrGoesIsForLaterTurnsToo() {
    let rule = schedule(tuesdays)
    let done = time("2026-12-29 12:00")
    let both = Turn(start: on("2026-12-27"), due: on("2026-12-29"))
    let start = rule.changed(both, to: Turn(start: on("2026-12-27")))
    #expect(rule.next(after: start, doneAt: done) == Turn(start: on("2027-01-05")))
    let due = rule.changed(start, to: Turn(start: on("2026-12-27"), due: on("2026-12-30")))
    #expect(
      rule.next(after: due, doneAt: done) == Turn(start: on("2027-01-02"), due: on("2027-01-05"))
    )
  }

  // One that an older build moved, which keeps no other day than the one it is on.
  @Test func aTurnMovedByAnOlderBuildCountsFromItsDate() {
    let done = time("2026-12-23 12:00")
    let turn = Turn(due: on("2026-12-23"))
    #expect(schedule(tuesdays).next(after: turn, doneAt: done).due == on("2026-12-29"))
    #expect(schedule(tuesdays, every: 2).next(after: turn, doneAt: done).due == on("2027-01-05"))
  }

  @Test(
    arguments: [
      (.any, "2026-12-25", "2026-12-25"), (tuesdays, "2026-12-22", "2026-12-22"),
      (tuesdays, "2026-12-23", "2026-12-29"), (.week([3, 6]), "2026-12-23", "2026-12-25"),
      (.month([RepeatRule.Days.lastDay]), "2027-02-10", "2027-02-28"),
      (.month([1]), "2026-12-25", "2027-01-01"), (dates("04-15"), "2026-12-25", "2027-04-15"),
    ] as [(RepeatRule.Days, String, String)]
  )
  func theFirstDayIsOnOrAfterADate(days: RepeatRule.Days, from: String, first: String) {
    // However many weeks, months, or years apart.
    for every in [1, 4] {
      #expect(schedule(days, every: every).firstDay(from: day(from)) == day(first))
    }
  }

  // Trash due on December 22, which nobody did.
  @Test(
    arguments: [
      ("2026-12-28 23:59", "2026-12-22", 1), ("2026-12-29 00:00", "2026-12-29", 2),
      ("2027-01-04 23:59", "2026-12-29", 2), ("2027-01-05 00:00", "2027-01-05", 3),
    ]
  )
  func aMissedTurnStaysMovesOrAddsUp(now: String, moved: String, count: Int) {
    let (turn, now) = (Turn(due: on("2026-12-22")), time(now))
    #expect(schedule(tuesdays).current(turn, at: now) == turn)
    #expect(schedule(tuesdays, .every).current(turn, at: now) == turn)
    #expect(schedule(tuesdays, .move).current(turn, at: now) == Turn(due: on(moved)))
    #expect(schedule(tuesdays).countToDo(from: turn, at: now) == 1)
    #expect(schedule(tuesdays, .move).countToDo(from: turn, at: now) == 1)
    #expect(schedule(tuesdays, .every).countToDo(from: turn, at: now) == count)
  }

  // Due on December 22 at 5:00 PM, and starting two days before at 9:00 AM.
  @Test func aTurnWithAStartIsReplacedWhenTheNextStarts() {
    let turn = Turn(start: at("2026-12-20 09:00"), due: at("2026-12-22 17:00"))
    let next = Turn(start: at("2026-12-27 09:00"), due: at("2026-12-29 17:00"))
    let starts = time("2026-12-27 09:00")
    let move = schedule(tuesdays, .move)
    #expect(move.current(turn, at: starts - 1) == turn)
    #expect(move.current(turn, at: starts) == next)
    // Done once it has started, though it isn't due yet, it goes past that one too.
    #expect(move.next(after: turn, doneAt: starts).due == at("2027-01-05 17:00"))
    let every = schedule(tuesdays, .every)
    #expect(every.countToDo(from: turn, at: starts - 1) == 1)
    #expect(every.countToDo(from: turn, at: starts) == 2)
  }

  // One that starts ten days before it is due starts before the last is even due, which stays on until
  // its day is over.
  @Test(
    arguments: [
      Turn(start: on("2026-12-12"), due: on("2026-12-22")),
      Turn(start: at("2026-12-12 09:00"), due: at("2026-12-22 17:00")),
    ]
  )
  func aTurnIsNotMissedBeforeItsDayIsOver(turn: Turn) {
    let move = schedule(tuesdays, .move)
    let midnight = time("2026-12-23 00:00")
    #expect(move.current(turn, at: midnight - 1) == turn)
    #expect(move.current(turn, at: midnight).due?.day(in: calendar) == day("2026-12-29"))
    // Done that evening, it is this turn that is done, and not the next.
    let next = move.next(after: turn, doneAt: time("2026-12-22 18:00"))
    #expect(next.due?.day(in: calendar) == day("2026-12-29"))
  }

  // The next starts later on the day that this one was due, and takes its place then.
  @Test func aTurnThatWasDueMakesWayTheSameDay() {
    let turn = Turn(start: at("2026-12-15 17:00"), due: at("2026-12-22 09:00"))
    let (move, starts) = (schedule(tuesdays, .move), time("2026-12-22 17:00"))
    #expect(move.current(turn, at: starts - 1) == turn)
    #expect(move.current(turn, at: starts).due == at("2026-12-29 09:00"))
  }

  @Test func saysWhenAMissedTurnNextChangesTheTask() {
    let (turn, now) = (Turn(due: on("2026-12-22")), time("2026-12-25 12:00"))
    let (next, later) = (time("2026-12-29 00:00"), time("2027-01-05 00:00"))
    for missed in [RepeatRule.Missed.move, .every] {
      let rule = schedule(tuesdays, missed)
      #expect(rule.nextChange(from: turn, after: now) == next)
      #expect(rule.nextChange(from: turn, after: next) == later)
    }
    #expect(schedule(tuesdays).nextChange(from: turn, after: now) == nil)
    #expect(afterDone(1, .week).nextChange(from: turn, after: now) == nil)
  }

  @Test func saysWhenATurnTookOverFromAMissedOne() {
    let turn = Turn(due: on("2026-12-22"))
    let (next, later) = (time("2026-12-29 00:00"), time("2027-01-05 00:00"))
    let move = schedule(tuesdays, .move)
    #expect(move.tookOver(from: turn, at: next - 1) == nil)
    #expect(move.tookOver(from: turn, at: next) == next)
    #expect(move.tookOver(from: turn, at: later - 1) == next)
    #expect(move.tookOver(from: turn, at: later) == later)
    #expect(move.tookOver(from: Turn(), at: later) == nil)
    for rule in [schedule(tuesdays), schedule(tuesdays, .every), afterDone(1, .week)] {
      #expect(rule.tookOver(from: turn, at: later) == nil)
    }
  }

  @Test(
    arguments: [
      schedule(.any, every: 999, .move), schedule(.week([1, 7]), .every),
      schedule(.month([1, RepeatRule.Days.lastDay])), schedule(dates("02-29", "10-15")),
      afterDone(3, .year),
    ]
  )
  func aRuleReadsAsItWasWritten(rule: RepeatRule) {
    #expect(RepeatRule(rule.value) == rule)
  }

  // A zone from a newer list than this one goes by UTC, rather than lose the task its repeat.
  @Test func aZoneItDoesNotKnowIsUTC() {
    let rule = RepeatRule(every: 1, .schedule(tuesdays, missed: .keep), zone: "Mars/Olympus")
    #expect(RepeatRule(rule.value) == rule)
    let done = time("2026-12-28 22:00")
    #expect(rule.next(after: Turn(due: on("2026-12-22")), doneAt: done).due == on("2027-01-05"))
  }
}
