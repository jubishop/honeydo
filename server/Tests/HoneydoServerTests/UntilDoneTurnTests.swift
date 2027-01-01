import AppSync
import FakeAPNs
import Foundation
import HTTPTypes
import HoneydoServer
import HoneydoSync
import Testing

// What the interval makes of a repeating task's turns, and of a template's entries.
@Suite(.timeLimit(.minutes(5)))
struct UntilDoneTurnTests {
  // Due every other day at 1:00 PM, from an hour after each test begins, then every 6 hours.
  private static func values(_ missed: RepeatRule.Missed) -> [FieldName: FieldValue] {
    dueLater.merging([
      .repeats: RepeatRule(every: 2, .schedule(.any, missed: missed), zone: losAngeles).value,
      .remindEvery: every(6, .hour),
    ]) { $1 }
  }

  // Each push's time and turn, such as "25 13:00 Due now, 2026-12-25".
  private static func heard(
    _ run: NotifiedHousehold.Run,
    for hours: Int
  ) async throws -> [String] {
    var heard: [String] = []
    for _ in 0..<hours {
      run.advance(by: hour)
      heard += try await run.pushes()
        .compactMap { push in
          guard let body = push.body else { return nil }
          return "\(shown(run.clock.time)) \(body), \(push.turn?.suffix(2) ?? "none")"
        }
    }
    return heard
  }

  // A turn that makes way ends its own, which the task kept overdue goes on with. Of several to do, the
  // latest takes over with its own reminder.
  @Test(
    arguments: [
      (
        RepeatRule.Missed.keep,
        ["27 08:00 Overdue, 25", "27 14:00 Overdue, 25", "27 20:00 Overdue, 25"]
      ),
      (.move, ["27 13:00 Due now, 27", "27 19:00 Overdue, 27"]),
      (.every, ["27 08:00 Overdue, 25", "27 13:00 Due now, 27", "27 19:00 Overdue, 27"]),
    ]
  )
  func aMissedTurnsRepeats(missed: RepeatRule.Missed, third: [String]) async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        try await run.ann.add(UUID(), "Trash", at: noon, Self.values(missed))
        #expect(
          try await Self.heard(run, for: 36) == [
            "25 13:00 Due now, 25", "25 19:00 Overdue, 25", "26 08:00 Overdue, 25",
            "26 14:00 Overdue, 25", "26 20:00 Overdue, 25",
          ]
        )
        #expect(try await Self.heard(run, for: 24) == third)
      }
    }
  }

  // The next turn reminds the evening before, while the one that nobody did is still the one to do.
  @Test func theNextTurnsReminderTakesOver() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        var values = Self.values(.move)
        values[.due] = .string("2026-12-25")
        values[.notifyAt] = .integer(noon - 18 * hour)
        try await run.ann.add(task, "Trash", at: noon, values)
        #expect(
          try await Self.heard(run, for: 30) == [
            "25 14:00 Reminder, 25", "25 20:00 Reminder, 25", "26 08:00 Overdue, 25",
            "26 14:00 Overdue, 25", "26 18:00 Reminder, 27",
          ]
        )
        // So a snooze is of the next one too, and so are the repeats after it.
        try await run.ann.edit(
          task,
          at: run.clock.time + 1,
          [.snoozedUntil: .integer(run.clock.time + hour)]
        )
        #expect(
          try await Self.heard(run, for: 14) == ["26 19:00 Reminder, 27", "27 08:00 Reminder, 27"]
        )
      }
    }
  }

  // A snooze of a repeat is of the turn that it was about, though the next has reminded since it began.
  @Test func aSnoozedRepeatKeepsItsTurn() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        // The second turn starts at noon on the 27th, and is due at 5:00 PM.
        var values = Self.values(.every)
        values.merge([
          .start: .integer(noon), .notifyWhenStarts: .bool(true), .due: .integer(noon + 5 * hour),
          .remindEvery: every(3, .hour),
        ]) { $1 }
        try await run.ann.add(task, "Trash", at: noon - 1, values)
        run.clock.advance(to: noon + 2 * day - hour)
        _ = try await run.pushes()
        #expect(
          try await Self.heard(run, for: 3) == ["27 12:00 Starts now, 27", "27 14:00 Overdue, 25"]
        )
        try await run.ann.edit(
          task,
          at: run.clock.time + 1,
          [.snoozedUntil: .integer(run.clock.time + hour)]
        )
        #expect(
          try await Self.heard(run, for: 5) == [
            "27 15:00 Reminder, 25", "27 17:00 Due now, 27",
          ]
        )
      }
    }
  }

  // Checking off or skipping one ends its repeats, and the next begins its own.
  @Test(arguments: RepeatRule.Missed.allCases)
  func aTurnThatIsDoneEndsItsRepeats(missed: RepeatRule.Missed) async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.add(task, "Trash", at: noon, Self.values(missed))
        #expect(try await Self.heard(run, for: 2) == ["25 13:00 Due now, 25"])
        try await run.ann.edit(
          task,
          at: run.clock.time,
          [.due: .integer(noon + hour + 2 * day), .start: .null, .snoozedUntil: .null]
        )
        #expect(
          try await Self.heard(run, for: 54) == ["27 13:00 Due now, 27", "27 19:00 Overdue, 27"]
        )
      }
    }
  }

  // Moved a day later, its repeats go along, and the next turn keeps its own day.
  @Test(arguments: [RepeatRule.Missed.move, .every])
  func aMovedTurnTakesItsRepeatsAlong(missed: RepeatRule.Missed) async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.add(task, "Trash", at: noon, Self.values(missed))
        try await run.ann.edit(
          task,
          at: noon + 1,
          [.due: .integer(noon + hour + day), .movedFrom: .string("2026-12-25")]
        )
        let first = ["26 13:00 Due now, 26", "26 19:00 Overdue, 26"]
        let second = ["27 13:00 Due now, 27", "27 19:00 Overdue, 27"]
        #expect(
          try await Self.heard(run, for: 59)
            == first + (missed == .every ? ["27 08:00 Overdue, 26"] : []) + second
        )
      }
    }
  }

  // An entry that a phone made from a template keeps on as any task does, and the template never does.
  @Test func aTemplatesEntriesRemindUntilDone() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let (template, entry) = (UUID(), UUID())
        let dates = TemplateDates(
          start: nil,
          due: Offset(days: 0),
          notifyAt: Offset(days: 0, minute: 17 * 60)
        )
        func push(
          _ type: RecordType,
          _ id: UUID,
          _ dates: [FieldName: FieldValue],
          _ clock: SyncClock,
          by phone: Phone
        ) async throws {
          let values: [FieldName: FieldValue] = [
            .title: .string("Trash"), .list: .id(Person.second.id),
            .assignedBy: .id(Person.owner.id), .remindEvery: every(2, .hour),
          ]
          let fields = values.merging(dates) { $1 }.mapValues { SyncField($0, clock: clock) }
          let answer = try await phone.push(SyncRecord(type: type, id: id, fields: fields))
          #expect(answer.status == .ok && answer.isEmpty, "\(answer.text)")
        }
        try await push(
          .template,
          template,
          dates.values,
          SyncClock(time: noon, counter: 0, phone: run.ann.id),
          by: run.ann
        )
        // Ben checks off the one before at 2:00 PM, which makes this one.
        run.advance(by: 2 * hour)
        try await push(
          .task,
          entry,
          [
            .due: .string("2026-12-25"), .notifyAt: .integer(noon + 5 * hour),
            .template: .id(template),
          ],
          .making(at: run.clock.time, on: run.ben.id),
          by: run.ben
        )
        #expect(
          try await run.heard(for: 20) == [
            "25 17:00 Reminder", "25 19:00 Reminder", "25 21:00 Reminder", "26 08:00 Overdue",
            "26 10:00 Overdue",
          ]
        )
        try await run.ben.complete(entry, at: run.clock.time)
        #expect(try await run.heard(for: 24) == [])
      }
    }
  }

  // Made after its own reminder would have come, as when the one before was done late in the day.
  @Test func anEntryMadeLateBeginsWithTheNext() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let clock = SyncClock.making(at: noon, on: run.ben.id)
        let values: [FieldName: FieldValue] = [
          .title: .string("Trash"), .list: .id(Person.second.id), .due: .string("2026-12-25"),
          .notifyAt: .integer(noon - 3 * hour), .remindEvery: every(2, .hour),
          .template: .id(UUID()),
        ]
        let fields = values.mapValues { SyncField($0, clock: clock) }
        let entry = SyncRecord(type: .task, id: UUID(), fields: fields)
        #expect(try await run.ben.push(entry).isEmpty)
        #expect(try await run.reminders() == [])
        #expect(try await run.heard(for: 4) == ["25 13:00 Reminder", "25 15:00 Reminder"])
      }
    }
  }
}
