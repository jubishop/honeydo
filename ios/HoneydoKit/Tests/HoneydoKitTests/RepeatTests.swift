import AppSync
import AppSyncPhone
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

private let zone = "America/Los_Angeles"

// Nil for what isn't a date, which no task here is due on.
private func on(_ text: String) -> Due? { Day(text).map(Due.day) }

// An hour of the day on it.
private func at(_ text: String, _ clock: Double) -> Due? {
  Day(text).map { Due(at: $0.start(in: losAngeles) + clock * hour) }
}

// A turn of trash due on this Tuesday, at an hour if it has one, which starts on the Sunday before and
// reminds on Monday at noon.
private func trashTurn(_ tuesday: String, at clock: Double? = nil) -> Turn {
  guard let day = Day(tuesday) else { return Turn() }
  return Turn(
    start: .day(day.adding(days: -2)),
    due: clock.map { at(tuesday, $0) } ?? .day(day),
    notifyAt: at(day.adding(days: -1).text, 12)?.time
  )
}

extension FakeTime {
  // Goes on to 9:00 AM on a day.
  fileprivate func go(to text: String) {
    guard let day = Day(text) else { return }
    advance(by: day.start(in: losAngeles).timeIntervalSince(now) + 9 * hour)
  }
}

private func weekly(
  _ days: Set<Int>,
  every: Int = 1,
  _ missed: RepeatRule.Missed = .keep
) -> RepeatRule {
  RepeatRule(every: every, .schedule(.week(days), missed: missed), zone: zone)
}

private func afterDone(_ every: Int, _ unit: RepeatRule.Unit) -> RepeatRule {
  RepeatRule(every: every, .done(unit), zone: zone)
}

// Due on Tuesdays.
private let trash = weekly([3])

extension Household {
  // Adds a repeating task to the person's own list, due on Tuesday, December 22 unless `due` differs.
  fileprivate func addRepeating(
    _ title: String,
    _ rule: RepeatRule,
    start: Due? = nil,
    due: Due? = on("2026-12-22"),
    notifyAt: Date? = nil
  ) throws {
    var draft = TaskDraft(list: .owner)
    draft.title = title
    draft.start = start
    draft.due = due
    draft.repeats = rule
    draft.notifyAt = notifyAt?.milliseconds
    try add(draft)
  }

  fileprivate func addTrash(_ turn: Turn, _ rule: RepeatRule) throws {
    try addRepeating(
      "Trash",
      rule,
      start: turn.start,
      due: turn.due,
      notifyAt: turn.notifyAt.map(Date.init(milliseconds:))
    )
  }

  // The dates of the turn that a task is on.
  fileprivate func dates(_ title: String) throws -> Turn {
    let task = try task(title)
    return Turn(start: task.start, due: task.due, notifyAt: task.notifyAt)
  }

  // When the next turn comes, as the app says it before skipping this one.
  fileprivate func next(_ title: String) throws -> String? {
    try skipQuestion(for: task(title))?.message
  }

  fileprivate func check(_ title: String, _ completed: Bool = true) throws {
    try setCompleted(task(title).id, completed)
  }

  // A task's turn on this day, as a notification sent now names it.
  fileprivate func turn(_ day: String, of title: String) throws -> PushTurn {
    PushTurn(day: try #require(Day(day)), written: try record(title).dateWritten)
  }

  fileprivate func isCurrent(_ turn: PushTurn, of title: String) throws -> Bool {
    let content = NotificationContent(category: .reminder, task: try task(title).id, turn: turn)
    return try store.read { try isCurrent(content, in: $0) }
  }
}

// A date as a sentence goes on with it, such as "Tue, Jan 5".
private func label(_ text: String) -> String? {
  Day(text)?.start(in: losAngeles)
    .formatted(Date.FormatStyle(losAngeles).weekday(.abbreviated).month(.abbreviated).day())
}

// What the app says of a next turn that is due on a date.
private func isDue(_ text: String) -> String? {
  label(text).map { "The next one is due \($0)." }
}

// Repeating tasks on a phone that Alex uses. It is Friday, December 25, 2026, at noon.
struct RepeatTests {
  @Test func checkingOffMovesTheTaskAndKeepsItsPlace() throws {
    try withHousehold { household, _ in
      try household.addRepeating("Trash", trash)
      try household.add("Dishes")
      try household.check("Trash")
      #expect(try household.open(.owner) == ["Dishes", "Trash"])
      #expect(try household.completed(.owner) == ["Trash"])
      let task = try household.task("Trash")
      #expect(!task.isCompleted && task.wasDone)
      #expect(task.due == on("2026-12-29"))
      #expect(task.timesDone == [noon.milliseconds])
      let record = try household.record("Trash")
      #expect(record.latestFields == [.due, .history, .snoozedUntil, .completedAt, .completedBy])
      #expect(record.integer(.completedAt) == nil)
    }
  }

  // Completed shows each once, by its last time, among the ordinary ones.
  @Test func completedShowsTheLastTime() throws {
    try withHousehold { household, time in
      try household.addRepeating("Trash", trash)
      try household.add("Dishes")
      try household.check("Trash")
      time.advance(by: hour)
      try household.check("Dishes")
      #expect(try household.completed(.owner) == ["Dishes", "Trash"])
      time.advance(by: 100 * hour)
      try household.check("Trash")
      #expect(try household.completed(.owner) == ["Trash", "Dishes"])
      #expect(
        try household.task("Trash").history(in: losAngeles).map(\.date)
          == [noon + 101 * hour, noon]
      )
      #expect(try household.task("Dishes").timesDone.isEmpty)
    }
  }

  // The trash wasn't taken out on December 22 or 29. It is the 29th.
  @Test(
    arguments: [
      (.keep, "2026-12-22", 1, "2027-01-05"), (.move, "2026-12-29", 1, "2027-01-05"),
      (.every, "2026-12-22", 2, "2026-12-29"),
    ] as [(RepeatRule.Missed, String, Int, String)]
  )
  func aMissedTurn(missed: RepeatRule.Missed, due: String, count: Int, next: String) throws {
    try withHousehold { household, time in
      try household.addRepeating("Trash", weekly([3], missed))
      time.advance(by: 4 * 24 * hour)
      let task = try household.task("Trash")
      #expect(task.due == on(due))
      #expect(task.countToDo == count)
      #expect(try household.store.read(household.dueCount) == 1)
      try household.check("Trash")
      #expect(try household.task("Trash").due == on(next))
      #expect(try household.task("Trash").countToDo == 1)

      try household.check("Trash", false)
      #expect(try household.task("Trash").due == on(due))
      #expect(try household.task("Trash").countToDo == count)
    }
  }

  // A task with a start to come waits in Upcoming, and then comes back on top.
  @Test func aTurnThatStartsLaterWaitsInUpcoming() throws {
    try withHousehold { household, time in
      let tree = afterDone(1, .week)
      try household.addRepeating(
        "Trees",
        tree,
        start: on("2026-12-23"),
        due: on("2026-12-25"),
        notifyAt: noon + hour
      )
      try household.add("Dishes")
      let place = try household.record("Trees").string(.position)
      try household.check("Trees")
      #expect(try household.upcoming(.owner) == ["Trees"])
      let next = try household.task("Trees")
      #expect(next.start == on("2026-12-30") && next.due == on("2027-01-01"))
      #expect(next.notifyAt == (noon + (7 * 24 + 1) * hour).milliseconds)

      // Put back, it is where it was.
      try household.check("Trees", false)
      #expect(try household.open(.owner) == ["Dishes", "Trees"])
      #expect(try household.completed(.owner).isEmpty)
      let record = try household.record("Trees")
      #expect(record.string(.position) == place)
      #expect(try household.task("Trees").start == on("2026-12-23"))
      #expect(record.integer(.notifyAt) == (noon + hour).milliseconds)

      try household.check("Trees")
      time.advance(by: 5 * 24 * hour)
      #expect(try household.open(.owner) == ["Trees", "Dishes"])
    }
  }

  // A mistaken tap, then a second, each undone.
  @Test func puttingBackUndoesTheLastTimes() throws {
    try withHousehold { household, _ in
      try household.addRepeating("Trash", weekly([3], .every))
      try household.check("Trash")
      try household.check("Trash")
      #expect(try household.task("Trash").due == on("2027-01-05"))
      try household.check("Trash", false)
      #expect(try household.task("Trash").due == on("2026-12-29"))
      #expect(try household.task("Trash").timesDone.count == 1)
      try household.check("Trash", false)
      #expect(try household.task("Trash").due == on("2026-12-22"))
      // With nothing more to put back.
      let before = try household.record("Trash")
      try household.check("Trash", false)
      #expect(try household.record("Trash") == before)
    }
  }

  // A turn of Monday, January 4, skipped early, on the day, and late.
  @Test(
    arguments: [
      (afterDone(3, .day), "2027-01-01", "2027-01-07"),
      (afterDone(3, .day), "2027-01-04", "2027-01-07"),
      (afterDone(3, .day), "2027-01-06", "2027-01-09"),
      (weekly([2]), "2027-01-01", "2027-01-11"),
      (weekly([2]), "2027-01-04", "2027-01-11"),
      (weekly([2]), "2027-01-13", "2027-01-18"),
      (weekly([2], .move), "2027-01-01", "2027-01-11"),
      (weekly([2], .move), "2027-01-04", "2027-01-11"),
      (weekly([2], .move), "2027-01-13", "2027-01-18"),
      (weekly([2], .every), "2027-01-01", "2027-01-11"),
      (weekly([2], .every), "2027-01-04", "2027-01-11"),
      (weekly([2], .every), "2027-01-13", "2027-01-11"),
    ]
  )
  func skippingGoesOnToTheNextTurn(rule: RepeatRule, skipped: String, next: String) throws {
    try withHousehold { household, time in
      try household.addRepeating("Trash", rule, due: on("2027-01-04"))
      try household.addRepeating("Water", rule, start: on("2027-01-04"), due: nil)
      time.go(to: skipped)
      let day = try #require(label(next))
      for (title, turn) in [
        ("Trash", Turn(due: on(next))), ("Water", Turn(start: on(next))),
      ] {
        #expect(try household.next(title)?.hasSuffix("\(day).") == true)
        try household.skip(household.task(title))
        #expect(try household.dates(title) == turn)
        // As if nothing happened, in its history or for its assigner.
        #expect(try household.task(title).history(in: losAngeles).isEmpty)
        let record = try household.record(title)
        #expect(record.fields[.history] == nil && record.fields[.completedBy] == nil)
      }
      #expect(try household.completed(.owner).isEmpty)
    }
  }

  @Test func theQuestionSaysWhenTheNextTurnComes() throws {
    try withHousehold { household, _ in
      let missed = weekly([3], .every)
      let weekAgo = on("2026-12-15")
      try household.addRepeating("Trash", trash)
      try household.addRepeating("Water", afterDone(1, .day))
      try household.addRepeating("Trees", afterDone(3, .year))
      try household.addRepeating("Mow", afterDone(1, .week), start: on("2026-12-25"), due: nil)
      try household.addRepeating("Papers", missed, due: weekAgo)
      try household.addRepeating("Glass", missed, start: weekAgo, due: nil)
      for (title, comes) in [
        ("Trash", "is due Tue, Dec 29"), ("Water", "is due tomorrow"),
        ("Trees", "is due Tue, Dec 25, 2029"), ("Mow", "starts Fri, Jan 1"),
        ("Papers", "was due Tue, Dec 22"), ("Glass", "started Tue, Dec 22"),
      ] {
        let question = try household.skipQuestion(for: household.task(title))
        #expect(question?.title == "Skip \u{201C}\(title)\u{201D}?")
        #expect(question?.message == "The next one \(comes).")
      }
    }
  }

  // One that an older build completed has to be put back first, as an ordinary one that is done.
  @Test func skipsOnlyATaskWithANextTurn() throws {
    try withHousehold { household, _ in
      try household.add("Dishes", due: on("2026-12-22"))
      try household.add("Taxes")
      try household.check("Taxes")
      try household.receiveSams(
        "Trash",
        [
          .due: .string("2026-12-22"), .repeats: trash.value,
          .completedAt: .integer(noon.milliseconds),
        ]
      )
      for title in ["Dishes", "Taxes", "Trash"] {
        let task = try household.task(title)
        #expect(try !task.hasNext && household.skipQuestion(for: task) == nil)
      }
    }
  }

  // Someone turned Repeat off before the question was answered.
  @Test func skippingLeavesATaskThatNoLongerRepeats() throws {
    try withHousehold { household, _ in
      try household.addRepeating("Trash", trash)
      let question = try #require(try household.skipQuestion(for: household.task("Trash")))
      try household.edit("Trash") { $0.repeats = nil }
      let before = try household.record("Trash")
      try household.skip(question)
      #expect(try household.record("Trash") == before)
    }
  }

  // Sam did it last. Alex checks off the next turn, skips the one after, and puts back the one Alex did,
  // which leaves Sam's. Nobody knows who did the one before that.
  @Test func checksOffAndSkipsTurnsOnTheOtherList() throws {
    try withHousehold { household, _ in
      var history = History()
      for day in ["2026-12-08", "2026-12-15"] {
        let time = try #require(at(day, 9)?.time)
        history.add(time, undo: History.Undo(turn: Turn(due: on(day))))
      }
      try household.receiveSams(
        "Trash",
        [
          .due: .string("2026-12-22"), .repeats: weekly([3], .every).value,
          .history: history.value, .completedBy: .id(Person.second.id),
        ]
      )
      func expect(
        _ due: String,
        _ timesDone: Int,
        by completer: Person?,
        line: SourceLocation = #_sourceLocation
      ) throws {
        let task = try household.task("Trash")
        #expect(task.due == on(due), sourceLocation: line)
        #expect(task.timesDone.count == timesDone, sourceLocation: line)
        #expect(task.completedBy == completer, sourceLocation: line)
      }
      try expect("2026-12-22", 2, by: .second)
      try household.check("Trash")
      try expect("2026-12-29", 3, by: .owner)
      try household.skip(household.task("Trash"))
      try expect("2027-01-05", 3, by: .owner)
      try household.check("Trash", false)
      try expect("2026-12-22", 2, by: .second)
      try household.check("Trash", false)
      try expect("2026-12-15", 1, by: nil)
    }
  }

  // Assigning a task takes its repeat and history along, and turning Repeat off leaves the history.
  @Test func theHistoryStaysWithTheTask() throws {
    try withHousehold { household, _ in
      try household.addRepeating("Trash", trash)
      try household.check("Trash")
      try household.edit("Trash") { $0.list = .second }
      let assigned = try household.task("Trash")
      #expect(assigned.list == .second && assigned.repeats == trash)
      #expect(assigned.timesDone.count == 1)
      #expect(try household.completed(.second) == ["Trash"])
      try household.edit("Trash") { $0.repeats = nil }
      let record = try household.record("Trash")
      #expect(record.latestFields == [.repeats])
      #expect(try household.task("Trash").timesDone.count == 1)
      #expect(try household.completed(.second).isEmpty)
      #expect(try household.open(.second) == ["Trash"])
    }
  }

  // The form shows the date that a missed turn moved to, which nothing has written, so an edit to one
  // date writes the others with it.
  @Test func anEditToAMovedTurnWritesItsDates() throws {
    try withHousehold { household, time in
      try household.addRepeating(
        "Trash",
        weekly([3], .move),
        start: on("2026-12-21"),
        notifyAt: noon - 72 * hour
      )
      time.advance(by: 4 * 24 * hour)
      try household.edit("Trash") { $0.note = "And recycling" }
      #expect(try household.record("Trash").latestFields == [.note])
      try household.edit("Trash") { $0.due = on("2026-12-31") }
      let record = try household.record("Trash")
      #expect(record.value(.start) == .string("2026-12-28"))
      #expect(record.value(.due) == .string("2026-12-31"))
      #expect(record.integer(.notifyAt) == (noon + 96 * hour).milliseconds)
      // Only that turn moved.
      try household.check("Trash")
      #expect(try household.task("Trash").due == on("2027-01-05"))
    }
  }

  // Trash of Tuesday, December 29, and a chore of every 2 weeks, of Friday, December 25, each done on
  // the day that its turn was moved to. The next one comes after the day it was moved from too.
  @Test(
    arguments: [
      (weekly([3]), "2026-12-29", "2026-12-28", "2027-01-05"),
      (weekly([3], .move), "2026-12-29", "2026-12-28", "2027-01-05"),
      (weekly([3], .every), "2026-12-29", "2026-12-28", "2027-01-05"),
      (weekly([3]), "2026-12-29", "2026-12-31", "2027-01-05"),
      (weekly([3], .move), "2026-12-29", "2026-12-31", "2027-01-05"),
      (weekly([3], .every), "2026-12-29", "2026-12-31", "2027-01-05"),
      (weekly([6], every: 2), "2026-12-25", "2026-12-28", "2027-01-08"),
      (weekly([6], every: 2, .move), "2026-12-25", "2026-12-28", "2027-01-08"),
      (weekly([6], every: 2, .every), "2026-12-25", "2026-12-28", "2027-01-08"),
    ]
  )
  func aMovedTurnStandsForItsOwnDay(
    rule: RepeatRule,
    from: String,
    to: String,
    next: String
  ) throws {
    try withHousehold { household, time in
      try household.addRepeating("Trash", rule, due: on(from))
      try household.edit("Trash") { $0.due = on(to) }
      let day = try #require(Day(to))
      time.advance(by: day.start(in: losAngeles).timeIntervalSince(noon) + 9 * hour)
      #expect(try household.next("Trash") == isDue(next))
      // Put back, it is moved again.
      for _ in 1...2 {
        try household.check("Trash")
        #expect(try household.task("Trash").due == on(next))
        try household.check("Trash", false)
        #expect(try household.task("Trash").due == on(to))
      }
      try household.skip(household.task("Trash"))
      #expect(try household.task("Trash").due == on(next))
    }
  }

  // Nobody did it on Monday, and on Tuesday, the day it was moved from, there is still only that one.
  @Test(arguments: RepeatRule.Missed.allCases)
  func theDayATurnWasMovedFromBringsNoOther(missed: RepeatRule.Missed) throws {
    try withHousehold { household, time in
      try household.addRepeating("Trash", weekly([3], missed), due: on("2026-12-29"))
      try household.edit("Trash") { $0.due = on("2026-12-28") }
      time.advance(by: 4 * 24 * hour)
      let task = try household.task("Trash")
      #expect(task.due == on("2026-12-28") && task.countToDo == 1)
      try household.check("Trash")
      #expect(try household.task("Trash").due == on("2027-01-05"))
    }
  }

  // Each new date takes along the day that the turn stands for, until the turn is back on it, and the
  // start of later turns, until that is the same.
  @Test func aMovedTurnsDayGoesWithItsDate() throws {
    try withHousehold { household, _ in
      try household.addRepeating("Trash", trash, start: on("2026-12-27"), due: on("2026-12-29"))
      func expect(
        _ fields: Set<FieldName>,
        movedFrom: String?,
        start: String? = nil
      ) throws {
        #expect(try household.record("Trash").latestFields == fields)
        let task = try household.task("Trash")
        #expect(task.movedFrom?.text == movedFrom)
        #expect(task.usual[.start] == start.map(FieldValue.string))
      }
      let dated: Set<FieldName> = [.due, .movedFrom, .usual, .snoozedUntil]
      try household.edit("Trash") { $0.due = on("2026-12-28") }
      try expect(dated, movedFrom: "2026-12-29", start: "2026-12-27")
      try household.edit("Trash") { $0.start = on("2026-12-26") }
      // Two days before the date, as later turns still have it.
      let started: Set<FieldName> = [.start, .position, .snoozedUntil, .usual]
      try expect(started, movedFrom: "2026-12-29", start: "2026-12-27")
      try household.edit("Trash") { $0.due = on("2026-12-30") }
      try expect(dated, movedFrom: "2026-12-29", start: "2026-12-27")
      try household.edit("Trash") { $0.due = on("2026-12-29") }
      try expect(dated, movedFrom: nil, start: "2026-12-27")
      // With no due date, it is on the day it starts.
      try household.edit("Trash") { $0.due = nil }
      try expect(dated, movedFrom: "2026-12-29", start: "2026-12-29")
      #expect(try household.next("Trash") == "The next one starts Tue, Jan 5.")
      try household.edit("Trash") { $0.repeats = nil }
      try expect([.repeats, .movedFrom, .usual], movedFrom: nil)
      #expect(try household.record("Trash").value(.movedFrom) == .null)
    }
  }

  // Trash of Tuesday, December 29, moved to the day before, two days after, or past the next one, with its
  // start and reminder left alone.
  @Test(
    arguments: [
      ("2026-12-28", "2027-01-05"), ("2026-12-31", "2027-01-05"), ("2027-01-06", "2027-01-12"),
    ],
    RepeatRule.Missed.allCases
  )
  func aMovedTurnLeavesTheOtherDatesOfLaterOnes(
    days: (to: String, next: String),
    missed: RepeatRule.Missed
  ) throws {
    try withHousehold { household, time in
      let next = trashTurn(days.next)
      var moved = trashTurn("2026-12-29")
      try household.addTrash(moved, weekly([3], missed))
      moved.due = on(days.to)
      try household.edit("Trash") { $0.due = moved.due }
      time.go(to: days.to)
      // Put back, it is moved again.
      for _ in 1...2 {
        #expect(try household.dates("Trash") == moved)
        try household.check("Trash")
        #expect(try household.dates("Trash") == next)
        try household.check("Trash", false)
      }
      try household.skip(household.task("Trash"))
      #expect(try household.dates("Trash") == next)
    }
  }

  // Nobody did it by Sunday, when the next one starts.
  @Test(arguments: ["2026-12-28", "2026-12-31"])
  func aMovedTurnThatPassesLeavesTheOtherDatesOfLaterOnes(to: String) throws {
    try withHousehold { household, time in
      try household.addTrash(trashTurn("2026-12-29"), weekly([3], .move))
      try household.edit("Trash") { $0.due = on(to) }
      time.go(to: "2027-01-03")
      #expect(try household.dates("Trash") == trashTurn("2027-01-05"))
      time.go(to: "2027-01-10")
      #expect(try household.dates("Trash") == trashTurn("2027-01-12"))
    }
  }

  // Trash due at 5:00 PM is moved to Monday at noon, and starts and reminds sooner for that.
  @Test func whatChangesAlongWithTheDayIsForThatTurnAlone() throws {
    try withHousehold { household, time in
      try household.addTrash(trashTurn("2026-12-29", at: 17), trash)
      let moved = Turn(
        start: on("2026-12-26"),
        due: at("2026-12-28", 12),
        notifyAt: at("2026-12-27", 18)?.time
      )
      try household.edit("Trash") { draft in
        // Whichever of them changes first.
        draft.start = moved.start
        draft.due = moved.due
        draft.notifyAt = moved.notifyAt
      }
      time.go(to: "2026-12-28")
      for _ in 1...2 {
        #expect(try household.dates("Trash") == moved)
        try household.check("Trash")
        #expect(try household.dates("Trash") == trashTurn("2027-01-05", at: 17))
        try household.check("Trash", false)
      }
      // Back on its own day, it still has the others that it was given.
      try household.edit("Trash") { $0.due = at("2026-12-29", 12) }
      try household.check("Trash")
      #expect(try household.dates("Trash") == trashTurn("2027-01-05", at: 17))
    }
  }

  // The same with a start and a reminder that only that turn has, or only the others.
  @Test func whatIsAddedOrRemovedAlongWithTheDayIsForThatTurnAlone() throws {
    try withHousehold { household, _ in
      let (usual, plain) = (trashTurn("2026-12-29"), Turn(due: on("2026-12-29")))
      let next = trashTurn("2027-01-05")
      for (before, during, after) in [
        (plain, usual, Turn(due: next.due)), (usual, plain, next),
      ] {
        try household.addTrash(before, trash)
        try household.edit("Trash") { draft in
          draft.due = on("2026-12-28")
          draft.start = during.start
          draft.notifyAt = during.notifyAt
        }
        try household.check("Trash")
        #expect(try household.dates("Trash") == after)
        try household.delete(household.task("Trash").id)
      }
    }
  }

  // Trash of Tuesday at 5:00 PM is moved to Monday at noon, and one more thing changes in another edit.
  @Test(
    arguments: [
      // Another hour of the same day.
      (Turn(notifyAt: at("2026-12-28", 9)?.time), Turn(notifyAt: at("2027-01-04", 9)?.time)),
      // The day before the date.
      (Turn(notifyAt: at("2026-12-27", 18)?.time), Turn(notifyAt: at("2027-01-04", 18)?.time)),
      (Turn(start: on("2026-12-25")), Turn(start: on("2027-01-02"))),
      (Turn(start: at("2026-12-27", 8)), Turn(start: at("2027-01-03", 8))),
      (Turn(due: at("2026-12-28", 15)), Turn(due: at("2027-01-05", 15))),
    ]
  )
  func whatChangesOnItsOwnOnAMovedTurnIsForLaterTurnsToo(change: Turn, later: Turn) throws {
    try withHousehold { household, time in
      try household.addTrash(trashTurn("2026-12-29", at: 17), trash)
      try household.edit("Trash") { $0.due = at("2026-12-28", 12) }
      time.advance(by: hour)
      try household.edit("Trash") { draft in
        if let start = change.start { draft.start = start }
        if let due = change.due { draft.due = due }
        if let time = change.notifyAt { draft.notifyAt = time }
      }
      time.go(to: "2026-12-28")
      try household.check("Trash")
      let usual = trashTurn("2027-01-05", at: 17)
      let next = Turn(
        start: later.start ?? usual.start,
        due: later.due ?? usual.due,
        notifyAt: later.notifyAt ?? usual.notifyAt
      )
      #expect(try household.dates("Trash") == next)
    }
  }

  // So does a start or reminder that comes or goes.
  @Test func whatIsAddedOrRemovedOnItsOwnIsForLaterTurnsToo() throws {
    try withHousehold { household, _ in
      let plain = Turn(due: on("2026-12-29"))
      for (before, after) in [(plain, trashTurn("2026-12-28")), (trashTurn("2026-12-29"), plain)] {
        try household.addTrash(before, trash)
        try household.edit("Trash") { $0.due = on("2026-12-28") }
        try household.edit("Trash") { draft in
          draft.start = after.start
          draft.notifyAt = after.notifyAt
        }
        try household.check("Trash")
        let isPlain = after == plain
        let next = trashTurn("2027-01-05")
        #expect(try household.dates("Trash") == (isPlain ? Turn(due: next.due) : next))
        try household.delete(household.task("Trash").id)
      }
    }
  }

  // Assigning a task back clears its reminder for good, though its date changes too.
  @Test func assigningAMovedTurnBackClearsTheReminderOfLaterOnes() throws {
    try withHousehold { household, _ in
      let turn = trashTurn("2026-12-29")
      try household.receiveAssigned(
        "Trash",
        turn.values.merging([.repeats: trash.value]) { $1 }
      )
      try household.edit("Trash") { draft in
        draft.due = on("2026-12-28")
        draft.list = .second
      }
      let next = try household.task("Trash").repeats?
        .next(after: household.task("Trash").turn, doneAt: noon)
      #expect(next == Turn(start: on("2027-01-03"), due: on("2027-01-05")))
    }
  }

  // Trash moved from Tuesday to Monday goes to every 2 weeks, on Tuesdays as before or on Mondays. Later
  // turns start and remind as long before the date as they usually do.
  @Test func anotherScheduleKeepsTheOtherDatesOfLaterTurns() throws {
    try withHousehold { household, _ in
      for (weekday, next) in [(3, "2027-01-12"), (2, "2027-01-11")] {
        try household.addTrash(trashTurn("2026-12-29"), trash)
        try household.edit("Trash") { $0.due = on("2026-12-28") }
        try household.edit("Trash") { $0.repeats = weekly([weekday], every: 2) }
        try household.check("Trash")
        #expect(try household.dates("Trash") == trashTurn(next))
        try household.delete(household.task("Trash").id)
      }
    }
  }

  // With the day left alone, a time, start, or reminder that changes does for later turns too.
  @Test func whatChangesOnItsOwnIsForLaterTurnsToo() throws {
    try withHousehold { household, _ in
      try household.addTrash(trashTurn("2026-12-29", at: 17), trash)
      try household.edit("Trash") { draft in
        draft.due = at("2026-12-29", 18)
        draft.start = on("2026-12-26")
      }
      try household.edit("Trash") { $0.notifyAt = at("2026-12-28", 20)?.time }
      try household.check("Trash")
      let next = Turn(
        start: on("2027-01-02"),
        due: at("2027-01-05", 18),
        notifyAt: at("2027-01-04", 20)?.time
      )
      #expect(try household.dates("Trash") == next)
    }
  }

  // An older build, or Done on a phone without the task, completes it as an ordinary one.
  @Test func aCompletedRepeatingTaskIsCheckedOffAsOfThen() throws {
    try withHousehold { household, time in
      let values: [FieldName: FieldValue] = [
        .due: .string("2026-12-22"), .repeats: weekly([3], .every).value,
        .completedAt: .integer((noon - hour).milliseconds),
      ]
      try household.receiveAssigned("Trash", values)
      // Its person's phone does this, not Alex's.
      try household.receiveSams("Vacuum", values)
      // This one isn't all there yet.
      let id = UUID()
      try household.perform(.done, on: id)
      #expect(try household.completed(.owner) == ["Trash"])
      time.advance(by: hour)
      try household.checkOffCompletedRepeats()
      let task = try household.task("Trash")
      #expect(!task.isCompleted && task.due == on("2026-12-29"))
      #expect(task.timesDone == [(noon - hour).milliseconds])
      #expect(try household.task("Vacuum").isCompleted)
      #expect(try household.store.read(Household.completedRepeats).isEmpty)
    }
  }

  // The phone that moves a completion into the history names whoever that was by, and never its own
  // person. An older build names nobody.
  @Test(arguments: [nil, Person.owner, .second])
  func aCompletedRepeatingTaskKeepsWhoDidIt(completer: Person?) throws {
    try withHousehold { household, _ in
      var values: [FieldName: FieldValue] = [
        .due: .string("2026-12-22"), .repeats: trash.value,
        .completedAt: .integer((noon - hour).milliseconds),
      ]
      if let completer { values[.completedBy] = .id(completer.id) }
      try household.receiveAssigned("Trash", values)
      #expect(try household.task("Trash").completedBy == completer)
      try household.checkOffCompletedRepeats()
      let task = try household.task("Trash")
      #expect(task.wasDone && task.completedBy == completer)
    }
  }

  // A rule from a newer build, or none, leaves a task that is done once.
  @Test func aRuleThePhoneCannotReadIsNone() throws {
    try withHousehold { household, _ in
      try household.receiveAssigned("Trash", [.repeats: .object(["from": .string("moon")])])
      try household.check("Trash")
      #expect(try household.task("Trash").isCompleted)
      try household.checkOffCompletedRepeats()
      #expect(try household.task("Trash").isCompleted)
    }
  }

  @Test func aButtonActsOnTheTurnItIsAbout() throws {
    try withHousehold { household, _ in
      try household.addRepeating("Trash", trash)
      let task = try household.task("Trash").id
      let first = try household.turn("2026-12-22", of: "Trash")
      let second = try household.turn("2026-12-29", of: "Trash")
      func isCurrent(_ turn: PushTurn) throws -> Bool {
        try household.isCurrent(turn, of: "Trash")
      }
      #expect(try isCurrent(first) && isCurrent(second))
      try household.perform(.done, on: task, turn: first)
      #expect(try household.task("Trash").due == on("2026-12-29"))
      #expect(try !isCurrent(first) && isCurrent(second))
      // Pressed again, or on what another phone did first, it leaves the next one alone.
      let before = try household.record("Trash")
      for action in NotificationAction.allCases {
        try household.perform(action, on: task, turn: first)
      }
      #expect(try household.record("Trash") == before)
      try household.perform(.inAnHour, on: task, turn: second)
      #expect(try household.record("Trash").latestFields == [.snoozedUntil])
      // Pressed on another day, before this phone could open what it holds.
      try household.perform(.done, on: task, turn: second, at: noon + 200 * hour)
      #expect(try household.task("Trash").due == on("2027-01-05"))
      #expect(try household.task("Trash").timesDone.last == (noon + 200 * hour).milliseconds)
    }
  }

  // The time alone moved the task on from a turn that nobody did.
  @Test func aButtonOnATurnThatMadeWayDoesNothing() throws {
    try withHousehold { household, time in
      try household.addRepeating("Trash", weekly([3], .move))
      let task = try household.task("Trash").id
      let first = try household.turn("2026-12-22", of: "Trash")
      #expect(try household.isCurrent(first, of: "Trash"))
      time.advance(by: 4 * 24 * hour)
      #expect(try !household.isCurrent(first, of: "Trash"))
      let before = try household.record("Trash")
      try household.perform(.done, on: task, turn: first)
      #expect(try household.record("Trash") == before)
      // Pressed before then, it is done, though the phone could write that only now.
      try household.perform(.done, on: task, turn: first, at: noon)
      #expect(try household.task("Trash").timesDone == [noon.milliseconds])
      #expect(try household.task("Trash").due == on("2026-12-29"))
    }
  }

  // The reminder of Tuesday's turn comes on Monday evening, while the missed one is still on the list.
  @Test(
    arguments: [(.keep, "2027-01-05"), (.move, "2027-01-05"), (.every, "2026-12-29")]
      as [(RepeatRule.Missed, String)]
  )
  func aButtonOnTheNextTurnGoesPastAMissedOne(missed: RepeatRule.Missed, next: String) throws {
    try withHousehold { household, time in
      try household.addRepeating("Trash", weekly([3], missed))
      let task = try household.task("Trash").id
      let second = try household.turn("2026-12-29", of: "Trash")
      time.advance(by: 80 * hour)
      #expect(try household.isCurrent(second, of: "Trash"))
      try household.perform(.done, on: task, turn: second)
      #expect(try household.task("Trash").due == on(next))
      #expect(try household.task("Trash").timesDone.count == 1)
      // Pressed again, it leaves the one after alone.
      if missed != .every { #expect(try !household.isCurrent(second, of: "Trash")) }
      try household.check("Trash", false)
      #expect(try household.task("Trash").due == on("2026-12-22"))
    }
  }

  // Sam moved the date from Tuesday to the Sunday before, which this phone hasn't heard of.
  @Test func aButtonOnAnEarlierDateThanThePhoneKnowsWorks() throws {
    try withHousehold { household, time in
      try household.receiveAssigned(
        "Trash",
        [.due: .string("2026-12-29"), .repeats: trash.value]
      )
      let task = try household.task("Trash").id
      let sunday = PushTurn(day: try #require(Day("2026-12-27")), written: noon.milliseconds)
      time.advance(by: 48 * hour)
      #expect(try household.isCurrent(sunday, of: "Trash"))
      try household.perform(.done, on: task, turn: sunday)
      #expect(try household.task("Trash").timesDone == [(noon + 48 * hour).milliseconds])
      #expect(try household.task("Trash").due == on("2027-01-05"))
      // Pressed again, it leaves the next one alone.
      try household.perform(.done, on: task, turn: sunday)
      #expect(try household.task("Trash").timesDone.count == 1)
    }
  }

  // Done early, a task that counts from then is next due sooner than it was, or on the same day.
  @Test(arguments: [(3, "2026-12-28"), (11, "2027-01-05")])
  func aButtonOnATurnDoneEarlyDoesNothing(every: Int, next: String) throws {
    try withHousehold { household, time in
      try household.addRepeating("Water", afterDone(every, .day), due: on("2027-01-05"))
      let first = try household.turn("2027-01-05", of: "Water")
      #expect(try household.isCurrent(first, of: "Water"))
      time.advance(by: hour)
      try household.check("Water")
      #expect(try household.task("Water").due == on(next))
      #expect(try !household.isCurrent(first, of: "Water"))
      #expect(try household.isCurrent(household.turn(next, of: "Water"), of: "Water"))
      let before = try household.record("Water")
      try household.perform(.done, on: before.id, turn: first)
      #expect(try household.record("Water") == before)
    }
  }
}

@MainActor
@Suite(.timeLimit(.minutes(5)))
struct RepeatModelTests {
  // The time alone moves a missed turn, or adds the next to it.
  @Test func theListFollowsTheTurnsWhileTheAppIsOpen() async throws {
    let time = FakeTime()
    let household = try syncingHousehold(of: .owner, at: time)
    try household.addRepeating("Trash", weekly([3], .move))
    try household.addRepeating("Vacuum", weekly([4], .every), due: on("2026-12-23"))
    let sleeper = ManualSleeper()
    let model = ListModel(
      household: household,
      viewer: Viewer(person: .owner, names: testNames),
      sleeper: sleeper
    )
    model.start()
    let trash = try #require(model.list?.open.last)
    #expect(model.due(trash) == "Tue, Dec 22" && model.isOverdue(trash))
    await sleeper.sleeps(for: .seconds(84 * hour))
    time.advance(by: 84 * hour)
    sleeper.wake()
    await until { model.list?.open.last.flatMap(model.due) == "Today" }
    await sleeper.sleeps(for: .seconds(24 * hour))
    time.advance(by: 24 * hour)
    sleeper.wake()
    await until { model.list?.open.first?.countLabel == "2 to do" }
  }

  // On Friday, December 25, a turn of Tuesday the 15th and one of the 22nd are to do.
  @Test(
    arguments: [
      (nil, "2026-12-15", "Tue, Dec 15 \u{00B7} 2 to do"),
      ("2026-12-15", nil, "2 to do"),
      ("2026-12-22", nil, nil),
    ] as [(String?, String?, String?)]
  )
  func aRowTellsHowManyTurnsAreToDo(start: String?, due: String?, text: String?) throws {
    try withHousehold { household, _ in
      try household.addRepeating(
        "Trash",
        weekly([3], .every),
        start: start.flatMap(on),
        due: due.flatMap(on)
      )
      let model = ListModel(
        household: household,
        viewer: Viewer(person: .owner, names: testNames)
      )
      #expect(try model.dueAndCount(household.task("Trash")) == text)
    }
  }

  @Test func checksOffWhatSomethingElseCompleted() async throws {
    try await withApp(of: .owner) { app in
      try app.household.receiveAssigned(
        "Trash",
        [
          .due: .string("2026-12-22"), .repeats: trash.value,
          .completedAt: .integer(noon.milliseconds),
        ]
      )
      let model = ListModel(
        household: app.household,
        viewer: Viewer(person: .owner, names: testNames)
      )
      model.start()
      await until { model.list?.open.first?.due == on("2026-12-29") }
      #expect(model.list?.completed.map(\.timesDoneLabel) == ["Done 1 time"])
    }
  }

  @Test func theListSaysWhenATaskWasDoneAndMovesTo() throws {
    try withHousehold { household, _ in
      try household.addRepeating("Trash", trash)
      try household.check("Trash")
      let model = ListModel(
        household: household,
        viewer: Viewer(person: .owner, names: testNames)
      )
      model.start()
      let task = try #require(model.list?.completed.first)
      #expect(task.timesDoneLabel == "Done 1 time" && task.countLabel == nil)
      #expect(model.lastDone(task) == "Today")
      let question = try #require(model.skipQuestion(for: task))
      #expect(question.message == "The next one is due Tue, Jan 5.")
      model.skip(question)
      #expect(model.failure == nil)
      #expect(try household.task("Trash").due == on("2027-01-05"))
    }
  }

  // The other person did it, or skipped it, before the question was answered.
  @Test(arguments: RepeatRule.Missed.allCases, [false, true])
  func skipsOnlyTheTurnItAskedAbout(missed: RepeatRule.Missed, isSkipped: Bool) throws {
    try withHousehold { household, _ in
      try household.addRepeating("Trash", weekly([3], missed))
      let model = ListModel(
        household: household,
        viewer: Viewer(person: .owner, names: testNames)
      )
      let question = try #require(model.skipQuestion(for: household.task("Trash")))
      #expect(question.message == "The next one is due Tue, Dec 29.")
      if isSkipped { model.skip(question) } else { try household.check("Trash") }
      #expect(try household.task("Trash").due == on("2026-12-29"))
      let before = try household.record("Trash")
      model.skip(question)
      #expect(model.failure == nil)
      #expect(try household.record("Trash") == before)
    }
  }
}

// The form's Repeat section.
@MainActor
struct RepeatFormTests {
  @Test func repeatingATaskWithNoDateGivesItOne() throws {
    try withHousehold { household, _ in
      let form = form(household)
      #expect(form.repeats == .never && form.repeatSummary == nil)
      form.repeats = .onSchedule
      #expect(form.draft.due == on("2026-12-25"))
      #expect(form.draft.repeats == weekly([6]))
      #expect(form.repeatSummary == "Due every Friday.")
      // Without a date there is nothing to repeat, and the next one sets its own day.
      form.hasDueDate = false
      #expect(form.repeats == .never && form.draft.repeats == nil)
      form.hasStartDate = true
      form.repeats = .onSchedule
      #expect(form.draft.due == nil && form.draft.repeats == weekly([7]))
      #expect(form.repeatSummary == "Starts every Saturday.")
      form.hasDueDate = true
      form.hasStartDate = false
      #expect(form.repeats == .onSchedule)
    }
  }

  // The first picked day on or after the date the person chose, whichever they pick in between.
  @Test func pickingDaysMovesTheDate() throws {
    try withHousehold { household, _ in
      let form = form(household)
      form.hasDueDate = true
      form.hasStartDate = true
      form.startDate = noon - 48 * hour
      form.remindsUntilDone = true
      form.repeats = .onSchedule
      form.toggle(weekday: 3)
      #expect(form.draft.due == on("2026-12-25"))
      form.toggle(weekday: 6)
      #expect(form.draft.due == on("2026-12-29") && form.draft.start == on("2026-12-27"))
      #expect(form.notifyTime == noon + 97 * hour)
      // The last one stays.
      form.toggle(weekday: 3)
      #expect(form.isPicked(weekday: 3) && !form.isPicked(weekday: 6))
      form.toggle(weekday: 7)
      #expect(form.draft.due == on("2026-12-26"))
      form.toggle(weekday: 6)
      #expect(form.draft.due == on("2026-12-25") && form.draft.start == on("2026-12-23"))

      // A date chosen by hand moves only this turn.
      form.dueDate = noon + 24 * hour * 5
      #expect(form.draft.repeats == weekly([3, 6, 7]))
      #expect(form.draft.due == on("2026-12-30"))
      form.toggle(weekday: 3)
      #expect(form.draft.due == on("2027-01-01"))
    }
  }

  @Test func eachUnitStartsOnTheTasksDate() throws {
    try withHousehold { household, _ in
      let form = form(household)
      form.hasDueDate = true
      form.repeats = .onSchedule
      form.missed = .every
      form.repeatUnit = .month
      form.repeatEvery = 2
      #expect(form.isPicked(monthDay: 25) && form.repeatUnit.count(form.repeatEvery) == "2 months")
      form.toggle(monthDay: RepeatRule.Days.lastDay)
      form.toggle(monthDay: 25)
      #expect(form.repeatSummary == "Due every 2 months on the last day.")
      #expect(form.draft.due == on("2026-12-31"))
      form.repeatUnit = .year
      #expect(form.yearDays.map(form.label) == ["Dec 25"])
      #expect(form.draft.due == on("2026-12-25"))
      #expect(form.yearDate == noon - 12 * hour)
      form.add(yearDate: noon - 24 * hour * 30)
      #expect(form.yearDays.map(form.label) == ["Nov 25", "Dec 25"])
      for date in form.yearDays { form.remove(date) }
      #expect(form.yearDays.map(form.label) == ["Dec 25"])
      form.repeatUnit = .day
      #expect(form.repeatDays == .any && form.missed == .every)
      #expect(form.repeatSummary == "Due every 2 days.")

      form.repeats = .afterDone
      form.repeatUnit = .year
      form.repeatEvery = 3
      #expect(form.draft.repeats == afterDone(3, .year))
      form.repeats = .never
      form.repeats = .onSchedule
      #expect(form.repeatSummary == "Due every 2 days." && form.missed == .every)
      form.repeats = .afterDone
      #expect(form.draft.repeats == afterDone(3, .year))
    }
  }

  @Test func savesTheRuleAndSkipsATurn() throws {
    try withHousehold { household, _ in
      let new = form(household)
      new.draft.title = "Trash"
      new.repeats = .onSchedule
      #expect(!new.canSkip && new.skipQuestion == nil)
      new.save()
      #expect(new.failure == nil)
      let saved = try household.task("Trash")
      #expect(saved.repeats == weekly([6]))
      let edited = form(household, saved)
      #expect(edited.repeats == .onSchedule && !edited.hasChanges)
      edited.missed = .move
      edited.save()
      #expect(try household.record("Trash").latestFields == [.repeats])
      try household.check("Trash")

      let again = form(household, try household.task("Trash"))
      #expect(again.history.map(\.date) == [noon] && again.history.map(\.countLabel) == [nil])
      #expect(again.canSkip)
      let question = try #require(again.skipQuestion)
      #expect(question.message == "The next one is due Fri, Jan 8.")
      again.skip(question)
      #expect(again.failure == nil)
      #expect(try household.task("Trash").due == on("2027-01-08"))
    }
  }

  // The form keeps the task it opened with, which the other person can check off meanwhile.
  @Test func skippingLeavesTheFormUnsavedAndSaysSo() throws {
    try withHousehold { household, _ in
      try household.addRepeating("Trash", trash)
      let form = form(household, try household.task("Trash"))
      form.draft.note = "The blue bin"
      let question = try #require(form.skipQuestion)
      #expect(
        question.message == "The next one is due Tue, Dec 29. Your unsaved changes will be lost."
      )
      try household.check("Trash")
      form.skip(question)
      #expect(form.failure == nil)
      let task = try household.task("Trash")
      #expect(task.due == on("2026-12-29") && task.note.isEmpty)
    }
  }

  // The turn that the form opened with has made way for another by the time it asks.
  @Test func skippingFromAFormLeftOpenSkipsTheTurnItAsksAbout() throws {
    try withHousehold { household, time in
      try household.addRepeating("Trash", weekly([3], .move))
      time.go(to: "2026-12-26")
      let form = form(household, try household.task("Trash"))
      #expect(form.task?.due == on("2026-12-22"))
      time.go(to: "2026-12-30")
      let question = try #require(form.skipQuestion)
      #expect(question.message == "The next one is due Tue, Jan 5.")
      form.skip(question)
      #expect(form.failure == nil)
      #expect(try household.task("Trash").due == on("2027-01-05"))
    }
  }

  // The day that the schedule gave the task in the form is the one that a date chosen after it stands
  // for.
  @Test func aNewTasksFirstTurnCanBeMoved() throws {
    try withHousehold { household, time in
      let new = form(household)
      new.draft.title = "Trash"
      new.repeats = .onSchedule
      new.toggle(weekday: 3)
      new.toggle(weekday: 6)
      #expect(new.draft.due == on("2026-12-29"))
      new.dueDate = noon + 72 * hour
      new.save()
      time.advance(by: 72 * hour)
      try household.check("Trash")
      #expect(try household.task("Trash").due == on("2027-01-05"))
    }
  }

  // A date chosen while the form is off the schedule moves the turn as one chosen on it does. Trash is
  // moved to the day before, and from there to the day after.
  @Test(arguments: [TaskFormModel.Repeats.never, .afterDone])
  func comingBackToAScheduleKeepsTheTurnsDay(from other: TaskFormModel.Repeats) throws {
    try withHousehold { household, _ in
      try household.addRepeating("Trash", weekly([3]), due: on("2026-12-29"))
      for (days, date) in [(3, "2026-12-28"), (5, "2026-12-30")] {
        let form = form(household, try household.task("Trash"))
        form.repeats = other
        form.dueDate = noon + Double(days) * 24 * hour
        form.repeats = .onSchedule
        form.save()
        let task = try household.task("Trash")
        #expect(task.due == on(date) && task.repeats == weekly([3]))
        #expect(task.movedFrom?.text == "2026-12-29")
        #expect(try household.next("Trash") == isDue("2027-01-05"))
      }
    }
  }

  // The words follow what later turns do, not the turn that moves, and the start and reminder that the
  // form had before then are later ones' too, but not those that a turn gets along with its date.
  @Test func theFormTellsLaterTurnsFromTheOneThatMoves() throws {
    try withHousehold { household, time in
      let usual = trashTurn("2026-12-29")
      let new = form(household)
      new.draft.title = "Trash"
      new.draft.due = usual.due
      new.draft.start = usual.start
      new.repeats = .onSchedule
      new.draft.notifyAt = usual.notifyAt
      let summary = "Due every Tuesday. Starts 2 days before."
      #expect(new.repeatSummary == summary)
      new.dueDate = noon + 72 * hour
      #expect(new.repeatSummary == summary)
      new.save()
      time.go(to: "2026-12-28")
      try household.check("Trash")
      #expect(try household.dates("Trash") == trashTurn("2027-01-05"))

      let edited = form(household, try household.task("Trash"))
      edited.startDate = noon + 6 * 24 * hour
      #expect(edited.repeatSummary == "Due every Tuesday. Starts 5 days before.")
      edited.dueDate = noon + 10 * 24 * hour
      #expect(edited.repeatSummary == summary)
      // As it was when the form opened, whatever changed in between.
      edited.dueDate = noon + 11 * 24 * hour
      edited.startDate = noon + 9 * 24 * hour
      #expect(edited.draft.turn == trashTurn("2027-01-05") && !edited.hasChanges)
    }
  }

  // Picking other days moves the date from the day that the turn stands for, with the rest.
  @Test func pickingDaysForAMovedTurnKeepsTheOtherDatesOfLaterOnes() throws {
    try withHousehold { household, _ in
      try household.addTrash(trashTurn("2026-12-29"), trash)
      try household.edit("Trash") { $0.due = on("2026-12-28") }
      let form = form(household, try household.task("Trash"))
      #expect(!form.hasChanges)
      form.toggle(weekday: 4)
      form.toggle(weekday: 3)
      form.save()
      #expect(
        try household.dates("Trash")
          == Turn(
            start: on("2026-12-28"),
            due: on("2026-12-30"),
            notifyAt: at("2026-12-29", 12)?.time
          )
      )
      let task = try household.task("Trash")
      #expect(task.movedFrom == nil && task.usual.isEmpty)
    }
  }

  // Every 2 weeks from the date that the person chose, which is one of the schedule's days, whether
  // they set the date or the schedule first.
  @Test(arguments: [false, true])
  func aScheduleBeginsAtItsDate(isDateFirst: Bool) throws {
    try withHousehold { household, _ in
      let new = form(household)
      new.draft.title = "Trash"
      new.repeats = .onSchedule
      new.save()
      let edited = form(household, try household.task("Trash"))
      if isDateFirst { edited.dueDate = noon + 7 * 24 * hour }
      edited.repeatEvery = 2
      if !isDateFirst { edited.dueDate = noon + 7 * 24 * hour }
      edited.save()
      #expect(try household.task("Trash").due == on("2027-01-01"))
      try household.check("Trash")
      #expect(try household.task("Trash").due == on("2027-01-15"))
    }
  }

  @Test(
    arguments: [
      (weekly([3, 6]), "Due every Tuesday and Friday."),
      (weekly([1, 3, 6], every: 2), "Due every 2 weeks on Sunday, Tuesday, and Friday."),
      (schedule(.any), "Due every day."),
      (schedule(.month([1, 32])), "Due on the 1st and the last day of every month."),
      (
        schedule(.month([2, 3, 11, 13, 21, 24]), every: 6),
        "Due every 6 months on the 2nd, the 3rd, the 11th, the 13th, the 21st, and the 24th."
      ),
      (schedule(dates("10-15", "04-15")), "Due every April 15 and October 15."),
      (schedule(dates("02-29"), every: 4), "Due every 4 years on February 29."),
      (afterDone(1, .month), "Due 1 month after it's checked off."),
      (afterDone(3, .year), "Due 3 years after it's checked off."),
    ]
  )
  func theSummarySaysWhatTheRuleComesTo(rule: RepeatRule, summary: String) {
    #expect(rule.summary(of: Turn(due: on("2026-12-25")), in: losAngeles) == summary)
  }

  @Test(
    arguments: [
      ("2026-12-11", "2026-12-25", "Due every day. Starts 14 days before."),
      ("2026-12-24", "2026-12-25", "Due every day. Starts 1 day before."),
      ("2026-12-25", "2026-12-25", "Due every day. Starts the same day."),
      ("2026-12-25", nil, "Starts every day."),
    ]
  )
  func theSummarySaysWhenItStarts(start: String, due: String?, summary: String) {
    let turn = Turn(start: on(start), due: due.flatMap(on))
    #expect(Self.schedule(.any).summary(of: turn, in: losAngeles) == summary)
  }

  private nonisolated static func dates(_ texts: String...) -> RepeatRule.Days {
    .year(Set(texts.compactMap { Day("2028-\($0)").map(YearDay.init) }))
  }

  private nonisolated static func schedule(
    _ days: RepeatRule.Days,
    every: Int = 1
  ) -> RepeatRule {
    RepeatRule(every: every, .schedule(days, missed: .keep), zone: zone)
  }

  private func form(_ household: Household, _ task: TaskItem? = nil) -> TaskFormModel {
    TaskFormModel(
      household: household,
      viewer: Viewer(person: .owner, names: testNames),
      task: task,
      list: .owner
    ) {}
  }
}
