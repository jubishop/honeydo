import AppSync
import AppSyncServer
import FakeAPNs
import Foundation
import HTTPTypes
import HoneydoSync
import HummingbirdTesting
import SQLiteNIO
import Testing

@testable import HoneydoServer

let losAngeles = "America/Los_Angeles"

func every(_ count: Int, _ unit: RemindInterval.Unit) -> FieldValue {
  RemindInterval(every: count, unit, zone: losAngeles).value
}

let dueLater: [FieldName: FieldValue] = [
  .due: .integer(noon + hour), .notifyWhenDue: .bool(true),
]

// Due at 1:00 PM, an hour after each test begins, then every 2 hours.
let untilDone = dueLater.merging([.remindEvery: every(2, .hour)]) { $1 }

// The server's time where the phones are, such as "25 13:00".
func shown(_ time: Int, in zone: String = losAngeles) -> String {
  var style = Date.VerbatimFormatStyle(
    format: """
      \(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\
      \(minute: .twoDigits)
      """,
    timeZone: .gmt,
    calendar: Calendar(identifier: .gregorian)
  )
  if let zone = TimeZone(identifier: zone) { style.timeZone = zone }
  return Date(milliseconds: time).formatted(style)
}

extension NotifiedHousehold.Run {
  // What anyone hears of a task in the hours to come, each with its time, such as "25 13:00 Due now".
  func heard(
    for hours: Int,
    in zone: String = losAngeles
  ) async throws -> [String] {
    var heard: [String] = []
    for _ in 0..<hours {
      advance(by: hour)
      heard += try await reminders(in: zone)
    }
    return heard
  }

  // The same of what has come since the last look.
  func reminders(in zone: String = losAngeles) async throws -> [String] {
    try await pushes().compactMap(\.body).map { "\(shown(clock.time, in: zone)) \($0)" }
  }
}

// A task that reminds its person until it is done.
@Suite(.timeLimit(.minutes(5)))
struct UntilDoneTests {
  struct Times: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let values: [FieldName: FieldValue]
    let heard: [String]
  }

  // Each reminder comes once, and the last of them comes back, but not overnight.
  @Test(
    arguments: [
      Times(
        testDescription: "a start",
        values: [.start: .integer(noon + hour), .notifyWhenStarts: .bool(true)],
        heard: [
          "25 13:00 Starts now", "25 15:00 Reminder", "25 17:00 Reminder", "25 19:00 Reminder",
          "25 21:00 Reminder", "26 08:00 Reminder", "26 10:00 Reminder",
        ]
      ),
      Times(
        testDescription: "a due time",
        values: dueLater,
        heard: [
          "25 13:00 Due now", "25 15:00 Overdue", "25 17:00 Overdue", "25 19:00 Overdue",
          "25 21:00 Overdue", "26 08:00 Overdue", "26 10:00 Overdue",
        ]
      ),
      Times(
        testDescription: "both",
        values: [
          .start: .integer(noon + hour), .notifyWhenStarts: .bool(true),
          .due: .integer(noon + 6 * hour), .notifyWhenDue: .bool(true),
        ],
        heard: [
          "25 13:00 Starts now", "25 18:00 Due now", "25 20:00 Overdue", "26 08:00 Overdue",
          "26 10:00 Overdue",
        ]
      ),
      Times(
        testDescription: "another time, before it is due",
        values: [.due: .integer(noon + 8 * hour), .notifyAt: .integer(noon + 5 * hour)],
        heard: [
          "25 17:00 Reminder", "25 19:00 Reminder", "25 21:00 Overdue", "26 08:00 Overdue",
          "26 10:00 Overdue",
        ]
      ),
      Times(
        testDescription: "another time at night, and no dates",
        values: [.notifyAt: .integer(noon + 11 * hour)],
        heard: ["25 23:00 Reminder", "26 08:00 Reminder", "26 10:00 Reminder"]
      ),
    ]
  )
  func theLastReminderComesBack(times: Times) async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let values = times.values.merging([.remindEvery: every(2, .hour)]) { $1 }
        try await run.ann.assign(UUID(), "Trash", to: .second, at: noon, values)
        #expect(try await run.heard(for: 23) == times.heard)
      }
    }
  }

  // With nothing to begin from, as when one phone turned it on and another took the due time away.
  @Test func anIntervalAloneRemindsNobody() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        try await run.ann.add(UUID(), "Trash", at: noon, untilDone.merging([.due: .null]) { $1 })
        #expect(try await run.heard(for: 24) == [])
      }
    }
  }

  // The night is that of the person whose list it is on, not of whoever set the interval.
  @Test func pausesForThePersonsNight() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        let newYork = "America/New_York"
        try await run.register()
        var registration = run.ben.registration
        registration.timeZone = newYork
        #expect(try await run.ben.register(registration).status == .noContent)
        try await run.ann.assign(UUID(), "Trash", to: .second, at: noon, untilDone)
        #expect(
          try await run.heard(for: 20, in: newYork) == [
            "25 16:00 Due now", "25 18:00 Overdue", "25 20:00 Overdue", "26 08:00 Overdue",
            "26 10:00 Overdue",
          ]
        )
      }
    }
  }

  // Registered with a release from before the server kept where each person is, and not since.
  @Test func knowsWhereAPhoneWasFromBefore() async throws {
    struct Earlier: ServerApp {
      let definition = honeydo
      let migrations: [Migration] = [
        .syncTables, .notificationTables, .turnTable, .unusedTemplateTable,
      ]
      let phone: (id: UUID, token: String)

      func recordChanged(_ change: RecordChange, in transaction: Transaction) async throws {
        try await transaction.execute(
          """
          INSERT INTO devices (install, person, token, environment, topic, time_zone, badge)
          VALUES (?, ?, ?, 'production', ?, 'America/New_York', 0)
          """,
          [
            .text(phone.id.uuidString), .text(Person.second.id.uuidString), .text(phone.token),
            .text(Phone.topic),
          ]
        )
      }
    }

    try await NotifiedHousehold.with { household in
      let token = household.ids.ben.uuidString.lowercased().filter { $0 != "-" }
      try await buildApplication(
        Earlier(phone: (household.ids.ben, token + token)),
        configuration(in: household.directory, clock: household.clock)
      )
      .test(.router) { client in
        try await Phone(client, .second).add(UUID(), "Trash", at: noon, untilDone)
      }
      try await household.session { run async throws in
        #expect(
          try await run.heard(for: 18, in: "America/New_York") == [
            "25 16:00 Due now", "25 18:00 Overdue", "25 20:00 Overdue", "26 08:00 Overdue",
          ]
        )
      }
    }
  }

  // Ben lands in New York, where 8:00 AM comes 3 hours sooner. What his phone heard there already doesn't
  // come again, and an interval of days keeps the time that it was set for.
  @Test func movesWithThePerson() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        try await run.ann.assign(UUID(), "Trash", to: .second, at: noon, untilDone)
        try await run.ann.assign(
          UUID(),
          "Water",
          to: .second,
          at: noon,
          dueLater.merging([.remindEvery: every(1, .day)]) { $1 }
        )
        #expect(
          try await run.heard(for: 8) == [
            "25 13:00 Due now", "25 13:00 Due now", "25 15:00 Overdue", "25 17:00 Overdue",
            "25 19:00 Overdue",
          ]
        )
        var registration = run.ben.registration
        registration.timeZone = "America/New_York"
        #expect(try await run.ben.register(registration).status == .noContent)
        #expect(try await run.reminders() == [])
        #expect(
          try await run.heard(for: 17) == [
            "26 05:00 Overdue", "26 07:00 Overdue", "26 09:00 Overdue", "26 11:00 Overdue",
            "26 13:00 Overdue", "26 13:00 Overdue",
          ]
        )
      }
    }
  }

  // They go forward on March 14, when a day has 23 hours.
  @Test(
    arguments: [
      (every(1, .day), ["13 13:00 Due now", "14 13:00 Overdue", "15 13:00 Overdue"]),
      (every(24, .hour), ["13 13:00 Due now", "14 14:00 Overdue", "15 14:00 Overdue"]),
      (
        every(6, .hour),
        [
          "13 13:00 Due now", "13 19:00 Overdue", "14 08:00 Overdue", "14 14:00 Overdue",
          "14 20:00 Overdue", "15 08:00 Overdue", "15 14:00 Overdue",
        ]
      ),
    ] as [(FieldValue, [String])]
  )
  func keepsTimeWhenTheClocksChange(interval: FieldValue, heard: [String]) async throws {
    try await NotifiedHousehold.with { household in
      let saturday = noon + 78 * day
      household.clock.advance(to: saturday)
      try await household.session { run in
        try await run.register()
        let values = dueLater.merging([.due: .integer(saturday + hour), .remindEvery: interval]) {
          $1
        }
        try await run.ann.add(UUID(), "Trash", at: saturday, values)
        #expect(try await run.heard(for: 50) == heard)
      }
    }
  }

  // It goes on from the next time that the interval gives, rather than from when it was turned on.
  @Test(
    arguments: [
      (every(2, .hour), ["25 17:00 Overdue", "25 19:00 Overdue", "25 21:00 Overdue"]),
      (every(1, .day), ["26 13:00 Overdue"]),
    ] as [(FieldValue, [String])]
  )
  func beginsWithTheNextWhenTurnedOnLate(interval: FieldValue, heard: [String]) async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.add(task, "Trash", at: noon, dueLater)
        #expect(try await run.heard(for: 4) == ["25 13:00 Due now"])
        try await run.ann.edit(task, at: run.clock.time, [.remindEvery: interval])
        #expect(try await run.reminders() == [])
        #expect(try await run.heard(for: interval == every(1, .day) ? 21 : 6) == heard)
      }
    }
  }

  // Hours count on from the end of a snooze, and the rest keep their usual times.
  @Test(
    arguments: [
      // In an hour, twice.
      (every(2, .hour), [16: 17, 17: 18], ["16:00", "17:00", "18:00", "20:00", "08:00", "10:00"]),
      // Tomorrow at 8:00 AM, from a repeat.
      (every(2, .hour), [18: 32], ["16:00", "18:00", "08:00", "10:00"]),
      (every(3, .hour), [16: 17], ["16:00", "17:00", "20:00", "08:00", "11:00"]),
      (every(1, .day), [16: 17], ["16:00", "17:00"]),
      (every(1, .day), [16: 32], ["16:00", "08:00"]),
    ] as [(FieldValue, [Int: Int], [String])]
  )
  func aSnoozeHoldsItBack(
    interval: FieldValue,
    snoozes: [Int: Int],
    heard: [String]
  ) async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let (task, midnight) = (UUID(), noon - 12 * hour)
        let values: [FieldName: FieldValue] = [
          .notifyAt: .integer(midnight + 16 * hour), .remindEvery: interval,
        ]
        try await run.ann.add(task, "Trash", at: noon, values)
        var times: [String] = []
        for now in 13...35 {
          times += try await run.heard(for: 1)
          if let end = snoozes[now] {
            try await run.ann.edit(
              task,
              at: run.clock.time + 1,
              [.snoozedUntil: .integer(midnight + end * hour)]
            )
          }
        }
        #expect(times.map { $0.split(separator: " ")[1] } == heard.map { $0[...] })
        #expect(times.allSatisfy { $0.hasSuffix("Reminder") })
        // A day keeps its own time past both.
        if interval == every(1, .day) {
          #expect(try await run.heard(for: 10) == ["26 16:00 Reminder"])
        }
      }
    }
  }

  // Of all that it missed, the due time among them, only the latest goes, and the rest on time.
  @Test func anOutageLeavesOnlyTheLatest() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        try await run.ann.add(UUID(), "Trash", at: noon, untilDone)
        try await run.expectSent([])
      }
      household.clock.advance(to: noon + 6 * hour)
      try await household.session { run async throws in
        #expect(try await run.reminders() == ["25 18:00 Overdue"])
        #expect(try await run.heard(for: 2) == ["25 19:00 Overdue"])
      }
      // It was told of the morning's first before it went down for 3 days.
      household.clock.advance(to: noon + 20 * hour)
      try await household.session { run async throws in
        #expect(try await run.reminders() == ["26 08:00 Overdue"])
      }
      household.clock.advance(to: noon + 3 * day + 30 * minute)
      try await household.session { run async throws in
        #expect(try await run.reminders() == ["28 12:30 Overdue"])
        run.advance(by: 90 * minute)
        #expect(try await run.reminders() == ["28 14:00 Overdue"])
      }
    }
  }

  private static let ends: [[FieldName: FieldValue]] = [
    [.completedAt: .integer(noon + 2 * hour)],
    [.deleted: .bool(true), .deletedBy: .id(Person.second.id)],
    [.deleted: .bool(true), .deletedBy: .id(Person.second.id), .skipped: .bool(true)],
    [.remindEvery: .null],
    // Goes into a project, or into Someday.
    [.project: .id(UUID())],
    [.due: .null, .remindEvery: .null, .someday: .bool(true)],
  ]

  // Whichever of the two does so.
  @Test(arguments: ends, [Person.owner, .second])
  func stops(at end: [FieldName: FieldValue], by person: Person) async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.assign(task, "Trash", to: .second, at: noon, untilDone)
        #expect(try await run.heard(for: 2) == ["25 13:00 Due now"])
        let phone = person == .owner ? run.ann : run.ben
        try await phone.edit(task, at: run.clock.time, end)
        #expect(try await run.heard(for: 24) == [])
      }
    }
  }

  // It goes on from the next time still ahead, with none of those it missed.
  @Test(
    arguments: [
      ([.completedAt: .integer(noon + 2 * hour)], [.completedAt: .null]),
      (
        [.deleted: .bool(true), .deletedBy: .id(Person.owner.id)],
        [.deleted: .bool(false)]
      ),
      ([.remindEvery: .null], [.remindEvery: every(2, .hour)]),
    ] as [([FieldName: FieldValue], [FieldName: FieldValue])]
  )
  func goesOnOncePutBack(
    end: [FieldName: FieldValue],
    back: [FieldName: FieldValue]
  ) async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.add(task, "Trash", at: noon, untilDone)
        #expect(try await run.heard(for: 2) == ["25 13:00 Due now"])
        try await run.ann.edit(task, at: run.clock.time, end)
        #expect(try await run.heard(for: 4) == [])
        try await run.ann.edit(task, at: run.clock.time, back)
        #expect(try await run.reminders() == [])
        #expect(try await run.heard(for: 3) == ["25 19:00 Overdue", "25 21:00 Overdue"])
      }
    }
  }

  // Another interval or due time takes the place of the last at once.
  @Test(
    arguments: [
      ([.remindEvery: every(3, .hour)], ["16:00 Overdue", "19:00 Overdue", "08:00 Overdue"]),
      (
        [.due: .integer(noon + 5 * hour)],
        ["17:00 Due now", "19:00 Overdue", "21:00 Overdue", "08:00 Overdue"]
      ),
    ] as [([FieldName: FieldValue], [String])]
  )
  func followsAnEdit(edit: [FieldName: FieldValue], heard: [String]) async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.add(task, "Trash", at: noon, untilDone)
        #expect(try await run.heard(for: 2) == ["25 13:00 Due now"])
        try await run.ann.edit(task, at: run.clock.time, edit)
        #expect(try await run.heard(for: 18).map { String($0.dropFirst(3)) } == heard)
      }
    }
  }

  // Each takes the place of the one before, as does another try of one that Apple may have got already.
  @Test func theLatestReplacesTheRest() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.assign(
          task,
          "Trash",
          to: .second,
          at: noon,
          untilDone.merging([
            .start: .integer(noon + minute), .notifyWhenStarts: .bool(true),
            .notifyNow: .bool(true),
          ]) { $1 }
        )
        func ids() async throws -> [String?] {
          try await run.pushes().filter { $0.title != nil }.map { $0.headers["apns-collapse-id"] }
        }
        // That it was assigned is news of its own.
        #expect(try await ids() == ["\(task.uuidString):\(noon)"])
        let id = task.uuidString
        run.advance(by: minute)
        #expect(try await ids() == [id])
        run.clock.advance(to: noon + hour)
        #expect(try await ids() == [id])
        run.apns.answer { $0.title == "Trash" ? .status(503) : .status(200) }
        run.advance(by: 2 * hour)
        #expect(try await ids() == [id])
        run.advance(by: 2_000)
        #expect(try await ids() == [id])
        // What still waits for another try goes no more once the next has come.
        run.apns.answer { _ in .status(200) }
        run.clock.advance(to: noon + 5 * hour)
        #expect(try await ids() == [id])
        run.advance(by: hour)
        #expect(try await ids() == [])
      }
    }
  }

  // With "Overdue" from when its day is over.
  @Test func saysOverdueOnceItsDayIsOver() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        try await run.ann.add(
          UUID(),
          "Trash",
          at: noon,
          [
            .due: .string("2026-12-25"), .notifyAt: .integer(noon + hour),
            .remindEvery: every(8, .hour),
          ]
        )
        #expect(
          try await run.heard(for: 29) == [
            "25 13:00 Reminder", "25 21:00 Reminder", "26 08:00 Overdue", "26 16:00 Overdue",
          ]
        )
      }
    }
  }
}
