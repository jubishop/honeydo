import AppSync
import FakeAPNs
import Foundation
import HoneydoServer
import HoneydoSync
import Testing

private let week = 7 * day

// What the server makes of repeating tasks, whose turns pass with no phone open.
@Suite(.timeLimit(.minutes(1)))
struct RepeatTests {
  // Due on Fridays at 1:00 PM, from the one an hour after each test begins.
  private static func fridays(_ missed: RepeatRule.Missed) -> RepeatRule {
    RepeatRule(
      every: 1,
      .schedule(.week([6]), missed: missed),
      zone: "America/Los_Angeles"
    )
  }

  private static func due(_ missed: RepeatRule.Missed) -> [FieldName: FieldValue] {
    [
      .due: .integer(noon + hour), .notifyWhenDue: .bool(true),
      .repeats: fridays(missed).value,
    ]
  }

  private static func adding(_ time: Int, to history: History) -> History {
    var history = history
    history.add(time, undo: History.Undo(turn: Turn()))
    return history
  }

  // Checks off a task as a phone does, and returns the history it then has.
  @discardableResult
  private static func checkOff(
    _ task: UUID,
    by phone: Phone,
    _ missed: RepeatRule.Missed = .keep,
    due: Int = noon + hour,
    after history: History = History(),
    at time: Int
  ) async throws -> History {
    let turn = Turn(due: .time(due))
    var history = history
    history.add(time, undo: History.Undo(turn: turn))
    let next = fridays(missed).next(after: turn, doneAt: Date(milliseconds: time))
    var values = next.values
    values[.history] = history.value
    values[.completedBy] = .id(phone.person.id)
    values[.completedAt] = .null
    values[.snoozedUntil] = .null
    try await phone.edit(task, at: time, values)
    return history
  }

  // Kept overdue, a task is told of once, and again only for the turn that checking it off brings.
  @Test func aTaskKeptOverdueNotifiesOnce() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.add(task, "Trash", at: noon, Self.due(.keep))
        run.advance(by: hour)
        try await run.expectSent(["Ann: Trash / Due now (1)"])
        for _ in 1...2 {
          run.advance(by: week)
          try await run.expectSent([])
        }
        try await Self.checkOff(task, by: run.ann, at: run.clock.time)
        try await run.expectSent([])
        run.advance(by: week)
        try await run.expectSent(["Ann: Trash / Due now (1)"])
      }
    }
  }

  // Each turn is told of as it comes, once, and the badge counts the task once.
  @Test(arguments: [RepeatRule.Missed.move, .every])
  func eachMissedTurnNotifiesWithNoPhoneOpen(missed: RepeatRule.Missed) async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.add(task, "Trash", at: noon, Self.due(missed))
        run.advance(by: hour)
        var turns: [String?] = []
        for _ in 1...4 {
          let pushes = try await run.pushes()
          #expect(pushes.map(\.body) == ["Due now"] && pushes.map(\.badge) == [1])
          turns += pushes.map(\.turn)
          run.advance(by: week - 1)
          try await run.expectSent([])
          run.advance(by: 1)
        }
        #expect(turns == ["2026-12-25", "2027-01-01", "2027-01-08", "2027-01-15"])
      }
    }
  }

  // The turns that passed while it was deleted are to do, but remind nobody once it is put back.
  @Test func theTurnsMissedWhileItWasDeletedNotifyNobody() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.add(task, "Trash", at: noon, Self.due(.every))
        try await run.ann.delete(task, at: noon + 1)
        run.advance(by: hour + week)
        try await run.expectSent([])
        try await run.ann.restore(task, at: run.clock.time + 1)
        try await run.expectSent([])
        run.advance(by: week)
        try await run.expectSent(["Ann: Trash / Due now (1)"])
      }
    }
  }

  // The turn of Friday, January 1 is moved to the day before. The next is that of January 8.
  @Test(arguments: RepeatRule.Missed.allCases)
  func theDayATurnWasMovedFromNotifiesNobody(missed: RepeatRule.Missed) async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        let values = Self.due(missed).merging([.due: .integer(noon + hour + week)]) { $1 }
        try await run.ann.add(task, "Trash", at: noon, values)
        try await run.ann.edit(
          task,
          at: noon + 1,
          [.due: .integer(noon + hour + week - day), .movedFrom: .string("2027-01-01")]
        )
        run.advance(by: hour + week - day)
        try await run.expectSent(["Ann: Trash / Due now (1)"])
        run.advance(by: day)
        try await run.expectSent([])
        run.advance(by: week - 1)
        try await run.expectSent([])
        run.advance(by: 1)
        try await run.expectSent(missed == .keep ? [] : ["Ann: Trash / Due now (1)"])
      }
    }
  }

  // The turn of Friday, January 1 reminds the day before. Moved to that day, it reminds then or another
  // day sooner, and the next one on Thursday again.
  @Test(arguments: [RepeatRule.Missed.move, .every], [false, true])
  func laterTurnsRemindAsUsual(missed: RepeatRule.Missed, isSooner: Bool) async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let (task, due, reminder) = (UUID(), noon + hour + week, noon + week - day)
        let values = Self.due(missed)
          .merging([.due: .integer(due), .notifyAt: .integer(reminder)]) { $1 }
        try await run.ann.add(task, "Trash", at: noon, values)
        var moved: [FieldName: FieldValue] = [
          .due: .integer(due - day), .movedFrom: .string("2027-01-01"),
        ]
        if isSooner {
          moved[.notifyAt] = .integer(reminder - day)
          moved[.usual] = .object(["notifyAt": .integer(reminder)])
        }
        try await run.ann.edit(task, at: noon + 1, moved)
        for (time, body) in [
          (isSooner ? reminder - day : reminder, "Reminder"), (due - day, "Due now"),
          (reminder + week, "Reminder"), (due + week, "Due now"),
        ] {
          run.clock.advance(to: time - 1)
          #expect(try await run.pushes().allSatisfy { $0.title == nil })
          run.clock.advance(to: time)
          let alerts = try await run.pushes().filter { $0.title != nil }
          #expect(alerts.map(\.body) == [body])
        }
      }
    }
  }

  // The turn of Friday, January 1 moves to the day before, with no times of its own, or until after the
  // next one reminds, which still does so on time, the day before it is due.
  @Test(
    arguments: [RepeatRule.Missed.move, .every],
    [Turn(due: Day("2026-12-31").map(Due.day)), Turn(due: .time(noon + 2 * week - day + hour))]
  )
  func aMovedTurnHoldsUpNoLaterReminder(missed: RepeatRule.Missed, moved: Turn) async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let (task, reminder) = (UUID(), noon + week - day)
        let usual = Turn(due: .time(noon + hour + week), notifyAt: reminder)
        let values = Self.due(missed).merging(usual.values) { $1 }
        try await run.ann.add(task, "Trash", at: noon, values)
        let turn = Self.fridays(missed).changed(usual, to: moved)
        try await run.ann.edit(task, at: noon + 1, turn.values)
        run.clock.advance(to: reminder + week - 1)
        let early = try await run.pushes().filter { $0.title != nil }
        #expect(early.isEmpty)
        run.advance(by: 1)
        let reminders = try await run.pushes().filter { $0.title != nil }
        #expect(reminders.map(\.body) == ["Reminder"])
        #expect(reminders.map(\.turn) == ["2027-01-08"])
      }
    }
  }

  // The next turn starts on the day this one is due, which is still the one to do until that is over.
  @Test func aTurnIsToldOfThoughTheNextHasStarted() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        try await run.ann.add(
          UUID(),
          "Trash",
          at: noon,
          Self.due(.move).merging([.start: .string("2026-12-18")]) { $1 }
        )
        run.advance(by: hour)
        for _ in 1...2 {
          try await run.expectSent(["Ann: Trash / Due now (1)"])
          run.advance(by: 11 * hour - 1)
          try await run.expectSent([])
          run.advance(by: 1)
          try await run.expectSent(["Ann: (0)"])
          run.advance(by: 6 * day)
          try await run.expectSent(["Ann: (1)"])
          run.advance(by: 13 * hour)
        }
      }
    }
  }

  // Three days to do it, from its start, and another time to notify in between. The task that moves is
  // due again only on the new date.
  @Test(arguments: [(RepeatRule.Missed.move, 0), (.every, 1)])
  func eachTurnKeepsEveryTime(missed: RepeatRule.Missed, overdue: Int) async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let times: [FieldName: FieldValue] = [
          .start: .integer(noon + hour), .notifyWhenStarts: .bool(true),
          .notifyAt: .integer(noon + day), .due: .integer(noon + 3 * day),
          .notifyWhenDue: .bool(true),
          .repeats: RepeatRule(
            every: 1,
            .schedule(.week([2]), missed: missed),
            zone: "America/Los_Angeles"
          )
          .value,
        ]
        try await run.ann.add(UUID(), "Vacuum", at: noon, times)
        for count in [0, overdue] {
          run.clock.advance(to: run.clock.time + hour)
          try await run.expectSent(["Ann: Vacuum / Starts now (\(count))"])
          run.advance(by: day - hour)
          try await run.expectSent(["Ann: Vacuum / Reminder (\(count))"])
          run.advance(by: 2 * day)
          try await run.expectSent(["Ann: Vacuum / Due now (1)"])
          run.advance(by: 4 * day)
          try await run.expectSent([])
        }
      }
    }
  }

  // A time to notify long before the date comes for a turn before the one ahead of it is due.
  @Test func aTimeFarAheadOfTheDateNotifiesForEachTurn() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        try await run.ann.add(
          UUID(),
          "Pay rent",
          at: noon,
          [
            .due: .string("2027-01-15"), .notifyAt: .integer(noon + hour),
            .repeats: Self.fridays(.every).value,
          ]
        )
        run.advance(by: hour)
        var turns: [String?] = []
        for _ in 1...3 {
          turns += try await run.pushes().filter { $0.title != nil }.map(\.turn)
          run.advance(by: week)
        }
        #expect(turns == ["2027-01-15", "2027-01-22", "2027-01-29"])
      }
    }
  }

  // The reminder comes the evening before, while the turn that nobody did is still the one to do. Deleting
  // the task and putting it back leaves the snooze as it was.
  @Test(arguments: [false, true])
  func aSnoozeIsOfTheTurnItsReminderWasAbout(isDeletedMeanwhile: Bool) async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.add(
          task,
          "Trash",
          at: noon,
          [
            .due: .string("2026-12-25"), .notifyAt: .integer(noon - 16 * hour),
            .repeats: Self.fridays(.move).value,
          ]
        )
        run.advance(by: week - 16 * hour)
        let reminders = try await run.pushes()
        #expect(reminders.map(\.body) == ["Reminder"] && reminders.map(\.turn) == ["2027-01-01"])
        run.advance(by: minute)
        try await run.ann.edit(
          task,
          at: run.clock.time,
          [.snoozedUntil: .integer(run.clock.time + hour)]
        )
        if isDeletedMeanwhile {
          try await run.ann.delete(task, at: run.clock.time + 1)
          try await run.ann.restore(task, at: run.clock.time + 2)
        }
        run.advance(by: hour)
        let snoozed = try await run.pushes().filter { $0.title != nil }
        #expect(snoozed.map(\.body) == ["Reminder"] && snoozed.map(\.turn) == ["2027-01-01"])
      }
    }
  }

  // The next turn's reminder would have come the evening before, but the task was deleted then. So a snooze
  // made once it is back is of the one that did come, for the turn that nobody did.
  @Test func aSnoozeIsNotOfATurnWhoseReminderNeverCame() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.add(
          task,
          "Trash",
          at: noon,
          Self.due(.move).merging([.notifyAt: .integer(noon - 16 * hour)]) { $1 }
        )
        run.advance(by: hour)
        #expect(try await run.pushes().filter { $0.title != nil }.map(\.turn) == ["2026-12-25"])
        try await run.ann.delete(task, at: run.clock.time + 1)
        run.advance(by: week - 17 * hour)
        try await run.ann.restore(task, at: run.clock.time + 1)
        #expect(try await run.pushes().allSatisfy { $0.title == nil })
        try await run.ann.edit(
          task,
          at: run.clock.time + 2,
          [.snoozedUntil: .integer(run.clock.time + hour)]
        )
        run.advance(by: hour)
        let snoozed = try await run.pushes().filter { $0.title != nil }
        #expect(snoozed.map(\.turn) == ["2026-12-25"])
      }
    }
  }

  // A task with dates alone stops being overdue when it moves on, which no edit says.
  @Test func theBadgeFollowsATaskThatMoves() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        try await run.ann.add(
          UUID(),
          "Trash",
          at: noon - day,
          [
            .start: .string("2026-12-24"), .due: .string("2026-12-25"),
            .repeats: Self.fridays(.move).value,
          ]
        )
        try await run.expectSent([])
        run.clock.advance(to: noon + 6 * day - 12 * hour - 1)
        try await run.expectSent([])
        run.advance(by: 1)
        try await run.expectSent(["Ann: (0)"])
        run.advance(by: day)
        try await run.expectSent(["Ann: (1)"])
      }
    }
  }

  // Turns that came while the server was down, of which the last day's still say something.
  @Test func aServerThatWasDownGoesOnWithTheTurns() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        try await run.ann.add(UUID(), "Trash", at: noon, Self.due(.move))
        try await run.expectSent([])
      }
      household.clock.advance(to: noon + 2 * week + 2 * hour)
      try await household.session { run in
        try await run.expectSent(["Ann: Trash / Overdue (1)"])
        run.advance(by: week - hour)
        try await run.expectSent(["Ann: Trash / Due now (1)"])
      }
    }
  }

  // One that the next has taken the place of is no news either, though its day isn't over.
  @Test func aTurnThatMadeWayWhileTheServerWasDownNotifiesNobody() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        try await run.ann.add(
          UUID(),
          "Water",
          at: noon,
          [
            .due: .integer(noon + hour), .notifyWhenDue: .bool(true),
            .repeats: RepeatRule(
              every: 1,
              .schedule(.any, missed: .move),
              zone: "America/Los_Angeles"
            )
            .value,
          ]
        )
        try await run.expectSent([])
      }
      household.clock.advance(to: noon + day - hour)
      try await household.session { run in
        try await run.expectSent([])
        run.advance(by: 2 * hour)
        try await run.expectSent(["Ann: Water / Due now (1)"])
      }
    }
  }

  // Doing the oldest of several leaves one whose time has passed, which is no news.
  @Test func aTurnThatIsStillLateAfterACheckOffNotifiesNobody() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.add(task, "Trash", at: noon, Self.due(.every))
        run.advance(by: 2 * week + 2 * hour)
        #expect(try await run.sent().count == 1)
        try await Self.checkOff(task, by: run.ann, .every, at: run.clock.time)
        try await run.expectSent([])
        run.advance(by: week - hour)
        try await run.expectSent(["Ann: Trash / Due now (1)"])
      }
    }
  }

  @Test func eachTimeItIsDoneTellsTheAssigner() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        let switches: [FieldName: FieldValue] = [.notifyWhenDone: .bool(true)]
        try await run.ann.assign(
          task,
          "Trash",
          to: .second,
          at: noon,
          switches.merging([.due: .integer(noon + 7 * day), .repeats: Self.fridays(.keep).value]) {
            $1
          }
        )
        let done = ["Ann: Ben finished a task / Trash (0)"]
        var history = try await Self.checkOff(task, by: run.ben, at: noon + 1)
        try await run.expectSent(done)
        // Another of Ben's phones, which hadn't heard, does the same turn.
        history = try await Self.checkOff(task, by: run.ben, at: noon + 2)
        try await run.expectSent([])
        let next = noon + hour + week
        try await Self.checkOff(task, by: run.ben, due: next, after: history, at: noon + 3)
        try await run.expectSent(done)
        // Put back, then done again.
        try await run.ben.edit(task, at: noon + 4, [.history: history.value])
        try await run.expectSent([])
        history = try await Self.checkOff(
          task,
          by: run.ben,
          due: next,
          after: history,
          at: noon + 5
        )
        try await run.expectSent(done)

        // Ann, who assigned it, does a turn herself, and deletes the next before her phone syncs.
        let own = run.ann.write(
          task,
          at: noon + 6,
          [
            .history: Self.adding(noon + 6, to: history).value, .completedAt: .null,
            .completedBy: .id(Person.owner.id),
          ]
        )
        var record = own
        record.fields.merge(run.ann.write(task, at: noon + 7, [.completedAt: .null]).fields) { $1 }
        #expect(try await run.ann.push(record).isEmpty)
        try await run.expectSent([])
        history = Self.adding(noon + 6, to: history)

        // An older build completes it, which the next phone to see it makes a check-off.
        try await run.ben.completeUnnamed(task, at: noon + 8)
        try await run.expectSent(done)
        try await Self.checkOff(task, by: run.ben, due: next, after: history, at: noon + 9)
        try await run.expectSent([])
      }
    }
  }

  // Ann, who assigned it, does a turn, ends the repeat, and does it for good before her phone syncs.
  @Test func whatTheAssignerDidInTwoWaysTellsNobody() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.assign(
          task,
          "Trash",
          to: .second,
          at: noon,
          [
            .due: .integer(noon + 7 * day), .repeats: Self.fridays(.keep).value,
            .notifyWhenDone: .bool(true),
          ]
        )
        let ann = FieldValue.id(Person.owner.id)
        let writes: [[FieldName: FieldValue]] = [
          [.history: Self.adding(noon + 1, to: History()).value, .completedBy: ann],
          [.repeats: .null],
          [.completedAt: .integer(noon + 3), .completedBy: ann],
        ]
        var record = SyncRecord(type: .task, id: task)
        for (index, values) in writes.enumerated() {
          record.merge(run.ann.write(task, at: noon + index + 1, values).fields)
        }
        #expect(try await run.ann.push(record).isEmpty)
        try await run.expectSent([])
      }
    }
  }

  // What the assigner did before then is no news to them, though the server hears of it all at once.
  @Test func timesFromBeforeItWasAssignedTellNobody() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        var history = History()
        history.add(noon - day, undo: History.Undo(turn: Turn(due: .time(noon - day))))
        var record = run.ann.write(
          task,
          at: noon - day,
          Self.due(.keep).merging([.title: .string("Trash"), .history: history.value]) { $1 }
        )
        let assigned = run.ann.write(
          task,
          at: noon,
          [
            .list: .id(Person.second.id), .assignedBy: .id(Person.owner.id),
            .notifyNow: .bool(false), .notifyWhenDone: .bool(true),
          ]
        )
        record.fields.merge(assigned.fields) { $1 }
        #expect(try await run.ann.push(record).isEmpty)
        try await run.expectSent(["Ben: (1)"])
      }
    }
  }
}
