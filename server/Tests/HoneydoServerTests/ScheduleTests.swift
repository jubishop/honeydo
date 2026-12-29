import AppSync
import AppSyncServer
import Foundation
import HoneydoServer
import HoneydoSync
import Hummingbird
import HummingbirdTesting
import Testing

// When each notification comes, and to whom, as a task's switches say.
@Suite(.timeLimit(.minutes(5)))
struct ScheduleTests {
  @Test func aDueTimeNotifiesWhoseListItIsOn() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        try await run.ann.add(
          UUID(),
          "Call the plumber",
          at: noon,
          [.due: .integer(noon + hour), .notifyWhenDue: .bool(true)]
        )
        try await run.expectSent([])
        run.clock.advance(to: noon + hour - 1)
        try await run.expectSent([])
        run.clock.advance(to: noon + hour)
        try await run.expectSent(["Ann: Call the plumber / Due now (1)"])
        run.advance(by: hour)
        try await run.expectSent([])
      }
    }
  }

  // Checking off every item tells nobody, not even whoever assigned the task, and leaves the badge alone.
  @Test func aChecklistNotifiesNobody() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let (task, item) = (UUID(), UUID())
        func write(_ fields: [FieldName: FieldValue], by phone: Phone) async throws {
          let clock = SyncClock(time: run.clock.time, counter: 0, phone: phone.id)
          let held = SyncItem.held(fields.mapValues { SyncField($0, clock: clock) })
          try await phone.edit(task, at: run.clock.time, [.checklist: .items([item: held])])
        }
        try await run.ann.assign(
          task,
          "Pack",
          to: .second,
          at: noon,
          [.due: .string("2026-12-25"), .notifyWhenDone: .bool(true)]
        )
        try await run.expectSent(["Ben: (1)"])
        run.advance(by: 1)
        try await write([.text: .string("Passports"), .position: .string("5")], by: run.ann)
        run.advance(by: 1)
        try await write([.done: .bool(true)], by: run.ben)
        try await run.expectSent([])
        run.advance(by: 1)
        try await run.ben.complete(task, at: run.clock.time)
        try await run.expectSent(["Ann: Ben finished a task / Pack (0)"])
      }
    }
  }

  // Once, and a snooze repeats it. Assigning a task that is still to start tells its person at once.
  @Test func aStartTimeNotifiesWhoseListItIsOn() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.assign(
          task,
          "Hang the shelves",
          to: .second,
          at: noon,
          [
            .start: .integer(noon + hour), .notifyWhenStarts: .bool(true),
            .notifyNow: .bool(true),
          ]
        )
        try await run.expectSent(["Ben: Ann assigned you a task / Hang the shelves (0)"])
        run.clock.advance(to: noon + hour - 1)
        try await run.expectSent([])
        run.clock.advance(to: noon + hour)
        try await run.expectSent(["Ben: Hang the shelves / Starts now (0)"])
        try await run.ben.edit(
          task,
          at: run.clock.time,
          [.snoozedUntil: .integer(noon + 2 * hour)]
        )
        run.advance(by: hour)
        try await run.expectSent(["Ben: Hang the shelves / Reminder (0)"])
        run.advance(by: hour)
        try await run.expectSent([])
      }
    }
  }

  // It comes without any due date too.
  @Test func anotherTimeNotifiesWhoseListItIsOn() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        try await run.ann.assign(
          UUID(),
          "Renew passport",
          to: .second,
          at: noon,
          [.notifyAt: .integer(noon + 2 * day)]
        )
        try await run.expectSent([])
        run.advance(by: 2 * day)
        try await run.expectSent(["Ben: Renew passport / Reminder (0)"])
      }
    }
  }

  @Test func rightNowNotifiesThePersonAssigned() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.assign(
          task,
          "Pick up the cake",
          to: .second,
          at: noon,
          [.notifyNow: .bool(true)]
        )
        try await run.expectSent(["Ben: Ann assigned you a task / Pick up the cake (0)"])
        // A later edit assigns nothing.
        try await run.ann.edit(task, at: noon + 1, [.title: .string("Pick up the pie")])
        try await run.expectSent([])
      }
    }
  }

  @Test func whenDoneNotifiesWhoeverAssignedIt() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.assign(
          task,
          "Pick up the cake",
          to: .second,
          at: noon,
          [.notifyWhenDone: .bool(true)]
        )
        try await run.expectSent([])
        try await run.ben.complete(task, at: noon + 1)
        try await run.expectSent(["Ann: Ben finished a task / Pick up the cake (0)"])
        // Another of Ben's phones, which hadn't heard, completes it too.
        try await run.ben.complete(task, at: noon + 2)
        try await run.expectSent([])

        // Done again after it was put back is news again.
        try await run.ben.edit(task, at: noon + 3, [.completedAt: .null])
        try await run.expectSent([])
        try await run.ben.complete(task, at: noon + 4)
        try await run.expectSent(["Ann: Ben finished a task / Pick up the cake (0)"])
      }
    }
  }

  // An older build's completion, which names nobody, is always by the person whose list it is on.
  @Test func whenDoneSaysNothingOfWhatTheAssignerDid() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.assign(
          task,
          "Pick up the cake",
          to: .second,
          at: noon,
          [.notifyWhenDone: .bool(true)]
        )
        try await run.ann.complete(task, at: noon + 1)
        try await run.expectSent([])
        // Ben, whose phone hadn't heard, does it over.
        try await run.ben.complete(task, at: noon + 2)
        try await run.expectSent([])
        for (time, complete) in [
          (noon + 3, run.ben.completeUnnamed), (noon + 5, run.ben.complete),
        ] {
          try await run.ann.edit(task, at: time, [.completedAt: .null])
          try await run.expectSent([])
          try await complete(task, time + 1)
          try await run.expectSent(["Ann: Ben finished a task / Pick up the cake (0)"])
        }
      }
    }
  }

  // Ann moves it to her list, and is told of nothing but its reminders, which Ben no longer gets.
  @Test func aTaskMovedToOnesOwnListRemindsItsNewPerson() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        let due: [FieldName: FieldValue] = [
          .due: .integer(noon + hour), .notifyWhenDue: .bool(true),
        ]
        try await run.ben.add(task, "Pick up the cake", at: noon, due)
        try await run.expectSent([])
        try await run.ann.take(task, at: noon + 1, [.notifyWhenDue: .bool(true)])
        try await run.expectSent(["Ben: (0)"])
        run.advance(by: hour)
        try await run.expectSent(["Ann: Pick up the cake / Due now (1)"])
        try await run.ben.complete(task, at: run.clock.time)
        try await run.expectSent(["Ann: (0)"])
      }
    }
  }

  // One of Ann's phones assigns Ben a task that she had moved to her list, and later another, which hadn't
  // heard, hides it. That is one assignment, whichever phone syncs first.
  @Test(arguments: [false, true])
  func hidingATaskOnAnotherPhoneAssignsNothing(isHiddenFirst: Bool) async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ben.add(task, "Pick up the cake", at: noon)
        try await run.ann.take(task, at: noon + 1)
        func hide() async throws {
          try await run.ann.edit(
            task,
            at: noon + 4,
            [.markedPrivate: .bool(true), .assignedBy: .id(Person.owner.id)]
          )
          try await run.expectSent([])
        }
        if isHiddenFirst { try await hide() }
        try await run.ann.assign(
          task,
          nil,
          to: .second,
          at: noon + 2,
          [.notifyNow: .bool(true), .notifyWhenDone: .bool(true)]
        )
        try await run.expectSent(["Ben: Ann assigned you a task / Pick up the cake (0)"])
        if !isHiddenFirst { try await hide() }
        try await run.ben.complete(task, at: noon + 3)
        try await run.expectSent(["Ann: Ben finished a task / Pick up the cake (0)"])
      }
    }
  }

  @Test func everySwitchTogether() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.assign(
          task,
          "Pick up the cake",
          to: .second,
          at: noon,
          [
            .due: .integer(noon + 3 * hour), .notifyWhenDue: .bool(true),
            .notifyAt: .integer(noon + hour), .notifyNow: .bool(true),
            .notifyWhenDone: .bool(true),
          ]
        )
        try await run.expectSent(["Ben: Ann assigned you a task / Pick up the cake (1)"])
        run.advance(by: hour)
        try await run.expectSent(["Ben: Pick up the cake / Reminder (1)"])
        run.advance(by: 2 * hour)
        try await run.expectSent(["Ben: Pick up the cake / Due now (1)"])
        try await run.ben.complete(task, at: run.clock.time)
        try await run.expectSent(["Ann: Ben finished a task / Pick up the cake (0)"])
      }
    }
  }

  @Test func assigningWithEverySwitchOffNotifiesNobody() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.assign(
          task,
          "Pick up the cake",
          to: .second,
          at: noon,
          [.due: .integer(noon + 2 * day)]
        )
        run.advance(by: 3 * day)
        // Only the badge, once it was due.
        try await run.expectSent(["Ben: (1)"])
        try await run.ben.complete(task, at: run.clock.time)
        try await run.expectSent([])
      }
    }
  }

  // Even with the switches on, as when another phone took the times away.
  @Test func aDateWithoutATimeNeverNotifies() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        try await run.ann.add(
          UUID(),
          "Renew passport",
          at: noon,
          [
            .start: .string("2026-12-26"), .notifyWhenStarts: .bool(true),
            .due: .string("2026-12-25"), .notifyWhenDue: .bool(true),
          ]
        )
        run.advance(by: 3 * day)
        try await run.expectSent([])
      }
    }
  }

  // What the task is due for says the most, then what it starts for.
  @Test func twoAtOneTimeComeOnce() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let start: [FieldName: FieldValue] = [
          .start: .integer(noon + hour), .notifyWhenStarts: .bool(true),
          .notifyAt: .integer(noon + hour),
        ]
        try await run.ann.add(UUID(), "Hang the shelves", at: noon, start)
        try await run.ann.add(
          UUID(),
          "Call the plumber",
          at: noon,
          start.merging([.due: .integer(noon + hour), .notifyWhenDue: .bool(true)]) { $1 }
        )
        run.advance(by: hour)
        try await run.expectSent([
          "Ann: Call the plumber / Due now (1)", "Ann: Hang the shelves / Starts now (1)",
        ])
      }
    }
  }

  private static let changes: [[FieldName: FieldValue]] = [
    [.completedAt: .integer(noon + minute)],
    [.deleted: .bool(true)],
    [.start: .null, .due: .null, .notifyAt: .null],
    [.notifyWhenStarts: .bool(false), .notifyWhenDue: .bool(false), .notifyAt: .null],
    // Assigned back, which starts with every switch off.
    [
      .list: .id(Person.owner.id), .assignedBy: .id(Person.second.id),
      .notifyWhenStarts: .bool(false), .notifyWhenDue: .bool(false), .notifyAt: .null,
      .notifyNow: .bool(false), .notifyWhenDone: .bool(false),
    ],
  ]

  // Completing, deleting, clearing, or assigning a task back first.
  @Test(arguments: changes)
  func aTaskThatNoLongerCallsForItNotifiesNobody(
    _ change: [FieldName: FieldValue]
  ) async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.assign(
          task,
          "Pick up the cake",
          to: .second,
          at: noon,
          [
            .start: .integer(noon + day - hour), .notifyWhenStarts: .bool(true),
            .due: .integer(noon + 2 * day), .notifyWhenDue: .bool(true),
            .notifyAt: .integer(noon + day),
          ]
        )
        run.advance(by: minute)
        try await run.ben.edit(task, at: noon + minute, change)
        try await run.expectSent([])
        run.advance(by: day)
        try await run.expectSent([])
        run.advance(by: day)
        #expect(try await run.sent().allSatisfy { $0.contains(": (") })
      }
    }
  }

  @Test func aMovedTimeNotifiesOnlyThen() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.add(
          task,
          "Call the plumber",
          at: noon,
          [.due: .integer(noon + hour), .notifyWhenDue: .bool(true)]
        )
        try await run.ann.edit(task, at: noon + 1, [.due: .integer(noon + 3 * hour)])
        run.advance(by: hour)
        try await run.expectSent([])
        // Back to a time that has passed, then ahead again.
        try await run.ann.edit(task, at: run.clock.time + 1, [.due: .integer(noon + hour)])
        try await run.expectSent([])
        try await run.ann.edit(task, at: run.clock.time + 2, [.due: .integer(noon + 2 * hour)])
        run.advance(by: hour)
        try await run.expectSent(["Ann: Call the plumber / Due now (1)"])
      }
    }
  }

  // A time in the past, set then or by assigning or putting back the task after it.
  @Test func onlyATimeStillAheadNotifies() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let (late, assigned, back) = (UUID(), UUID(), UUID())
        let due: [FieldName: FieldValue] = [
          .start: .integer(noon + minute), .notifyWhenStarts: .bool(true),
          .due: .integer(noon + hour), .notifyWhenDue: .bool(true),
        ]
        for task in [assigned, back] {
          try await run.ann.add(task, "Call the plumber", at: noon, due)
          try await run.ann.complete(task, at: noon + 1)
        }
        run.advance(by: 2 * hour)
        try await run.ann.add(late, "Call the plumber", at: run.clock.time, due)
        for task in [assigned, back] {
          try await run.ann.edit(task, at: run.clock.time, [.completedAt: .null])
        }
        try await run.ann.assign(assigned, nil, to: .second, at: run.clock.time + 1, due)
        try await run.expectSent(["Ben: (1)"])
      }
    }
  }

  // Ben deletes a task that Ann assigned, and she puts it back once two of its times have passed.
  @Test func aDeletedTaskPutBackNotifiesOnlyOfTimesStillAhead() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.assign(
          task,
          "Pick up the cake",
          to: .second,
          at: noon,
          [
            .start: .integer(noon + hour), .notifyWhenStarts: .bool(true),
            .notifyAt: .integer(noon + 2 * hour), .due: .integer(noon + 3 * hour),
            .notifyWhenDue: .bool(true), .notifyNow: .bool(true),
          ]
        )
        try await run.expectSent(["Ben: Ann assigned you a task / Pick up the cake (1)"])
        try await run.ben.delete(task, at: noon + 1)
        run.advance(by: 2 * hour)
        try await run.expectSent([])
        try await run.ann.restore(task, at: run.clock.time + 1)
        try await run.expectSent(["Ben: (1)"])
        run.advance(by: hour)
        try await run.expectSent(["Ben: Pick up the cake / Due now (1)"])

        // What it told of before it was deleted, it doesn't tell of again, but it is overdue again.
        try await run.ben.delete(task, at: run.clock.time + 1)
        try await run.expectSent([])
        try await run.ann.restore(task, at: run.clock.time + 2)
        try await run.expectSent(["Ben: (1)"])
      }
    }
  }

  // A phone that had no connection set a time that passed before it could sync.
  @Test func aTimeThatPassedOfflineNotifiesLateWithinADay() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        run.advance(by: 2 * day)
        let now = run.clock.time
        let tasks = [
          ("Just now", now - 10 * minute), ("Late", now - 10 * minute - 1),
          ("Too late", now - day),
        ]
        .map { title, due in
          run.ben.write(
            UUID(),
            at: noon,
            [
              .title: .string(title), .list: .id(Person.owner.id),
              .assignedBy: .id(Person.second.id), .due: .integer(due), .notifyWhenDue: .bool(true),
            ]
          )
        }
        #expect(try await run.ben.push(tasks[0], tasks[1], tasks[2]).isEmpty)
        try await run.expectSent(["Ann: Just now / Due now (3)", "Ann: Late / Overdue (3)"])
      }
    }
  }

  // A phone that had no connection assigned a task whose time passed before it could sync, when the
  // server had reminded whoever's list it was on.
  @Test func aTaskAssignedOfflineRemindsItsNewPersonToo() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        let due: [FieldName: FieldValue] = [
          .due: .integer(noon + hour), .notifyWhenDue: .bool(true),
        ]
        try await run.ann.add(task, "Pick up the cake", at: noon, due)
        run.advance(by: hour)
        try await run.expectSent(["Ann: Pick up the cake / Due now (1)"])
        run.advance(by: minute)
        try await run.ann.assign(task, nil, to: .second, at: noon + minute, due)
        try await run.expectSent(["Ben: Pick up the cake / Due now (1)"])
        try await run.ben.edit(task, at: run.clock.time, [.title: .string("Pick up the pie")])
        try await run.expectSent([])
      }
    }
  }

  // The start moves on its own switch, and a time that passed offline comes late.
  @Test func aMovedStartNotifiesOnlyThen() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.add(
          task,
          "Hang the shelves",
          at: noon,
          [.start: .integer(noon + hour), .notifyWhenStarts: .bool(true)]
        )
        try await run.ann.edit(task, at: noon + 1, [.start: .integer(noon + 2 * hour)])
        run.advance(by: hour)
        try await run.expectSent([])
        run.advance(by: hour)
        try await run.expectSent(["Ann: Hang the shelves / Starts now (0)"])
        run.advance(by: hour)
        try await run.ann.edit(
          task,
          at: noon + 2 * hour + 1,
          [.start: .integer(noon + 160 * minute)]
        )
        try await run.expectSent(["Ann: Hang the shelves / Started (0)"])
      }
    }
  }

  // The buttons' writes. Neither snooze changes when the task is due.
  @Test func aSnoozeRepeatsTheNotification() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.assign(
          task,
          "Pick up the cake",
          to: .second,
          at: noon,
          [.due: .integer(noon + hour), .notifyWhenDue: .bool(true)]
        )
        // Only the badge, since "Right now" is off.
        try await run.expectSent(["Ben: (1)"])
        run.advance(by: hour)
        try await run.expectSent(["Ben: Pick up the cake / Due now (1)"])
        // In an hour, then tomorrow at 8:00 AM.
        try await run.ben.edit(
          task,
          at: run.clock.time,
          [.snoozedUntil: .integer(noon + 2 * hour)]
        )
        try await run.expectSent([])
        run.advance(by: hour)
        try await run.expectSent(["Ben: Pick up the cake / Reminder (1)"])
        try await run.ben.edit(
          task,
          at: run.clock.time,
          [.snoozedUntil: .integer(noon + 20 * hour)]
        )
        run.advance(by: 18 * hour)
        try await run.expectSent(["Ben: Pick up the cake / Reminder (1)"])

        // Done cancels the next one.
        try await run.ben.edit(task, at: run.clock.time, [.snoozedUntil: .integer(noon + day)])
        try await run.ben.complete(task, at: run.clock.time + 1)
        run.advance(by: day)
        try await run.expectSent([])
      }
    }
  }

  // The assigner's new time and the snooze both hold, as the later edit doesn't clear it.
  @Test func aSnoozeAndAMovedTimeBothNotify() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.assign(
          task,
          "Pick up the cake",
          to: .second,
          at: noon,
          [.due: .integer(noon + hour), .notifyWhenDue: .bool(true)]
        )
        // Only the badge, since "Right now" is off.
        try await run.expectSent(["Ben: (1)"])
        run.advance(by: hour)
        try await run.expectSent(["Ben: Pick up the cake / Due now (1)"])
        try await run.ben.edit(
          task,
          at: run.clock.time + 1,
          [.snoozedUntil: .integer(noon + 2 * hour)]
        )
        try await run.ann.edit(
          task,
          at: run.clock.time,
          [.due: .integer(noon + 3 * hour), .snoozedUntil: .null]
        )
        run.advance(by: hour)
        try await run.expectSent(["Ben: Pick up the cake / Reminder (1)"])
        run.advance(by: hour)
        try await run.expectSent(["Ben: Pick up the cake / Due now (1)"])
      }
    }
  }

  // A completion that reached the server after the task was deleted is no news.
  @Test func finishingADeletedTaskNotifiesNobody() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let task = UUID()
        try await run.ann.assign(
          task,
          "Pick up the cake",
          to: .second,
          at: noon,
          [.notifyWhenDone: .bool(true), .notifyNow: .bool(true)]
        )
        #expect(try await run.sent().count == 1)
        try await run.ann.edit(task, at: noon + 1, [.deleted: .bool(true)])
        try await run.ben.complete(task, at: noon + 2)
        try await run.expectSent([])
      }
    }
  }

  // A backup's server may have sent what it still lists as waiting, and phones push what it lost.
  @Test func aRestoredServerRepeatsNothing() async throws {
    try await NotifiedHousehold.with { household in
      let (waiting, lost, finished, later) = (UUID(), UUID(), UUID(), UUID())
      try await household.session { run in
        try await run.register()
        try await run.ann.add(
          waiting,
          "Waiting",
          at: noon,
          [.due: .integer(noon + hour), .notifyWhenDue: .bool(true)]
        )
        try await run.ann.assign(
          finished,
          "Finished",
          to: .second,
          at: noon,
          [.notifyWhenDone: .bool(true)]
        )
        try await run.ann.add(
          later,
          "Later",
          at: noon,
          [.due: .integer(noon + 5 * hour), .notifyWhenDue: .bool(true)]
        )
      }
      household.clock.advance(to: noon + 2 * hour)
      try await household.rotate()
      try await household.session { run in
        // Both phones were dropped, so nobody hears until each opens the app.
        try await run.ann.assign(
          lost,
          "Lost",
          to: .second,
          at: noon + minute,
          [.notifyNow: .bool(true), .notifyAt: .integer(noon + hour)]
        )
        try await run.ben.complete(finished, at: noon + minute)
        try await run.expectSent([])
        try await run.register()
        try await run.expectSent([])
        run.clock.advance(to: noon + 5 * hour)
        try await run.expectSent(["Ann: Later / Due now (2)"])
      }
    }
  }

  // Tasks from before the server sent notifications, or that a release without them changed.
  @Test func aServerThatStartsSchedulesTheTasksItHas() async throws {
    struct Earlier: ServerApp {
      let definition = honeydo
      let migrations: [Migration] = [.syncTables]
    }

    try await NotifiedHousehold.with { household in
      try await buildApplication(
        Earlier(),
        configuration(in: household.directory, clock: household.clock)
      )
      .test(.router) { client in
        try await Phone(client, .owner)
          .add(
            UUID(),
            "Call the plumber",
            at: noon,
            [.due: .integer(noon + hour), .notifyWhenDue: .bool(true)]
          )
      }
      try await household.session { run in
        // Before the server has gone over them, a phone that registers would get a badge apart.
        await run.clock.sleeps(for: .seconds(3600))
        try await run.register()
        run.advance(by: hour)
        try await run.expectSent(["Ann: Call the plumber / Due now (1)"])
      }
    }
  }
}
