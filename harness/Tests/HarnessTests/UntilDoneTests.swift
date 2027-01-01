import AppSync
import AppSyncHarness
import AppSyncPhone
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

// Reminders that go on until a task is done, as edits that two phones made apart merge.
@Suite(.timeLimit(.minutes(5)))
struct UntilDoneTests {
  // What Ben does in the 70th minute with the dishes, which Ann assigned him, due in an hour, and what she
  // does then, whose phone hasn't heard.
  struct Race: Sendable, CustomTestStringConvertible {
    let testDescription: String
    // How often they remind him before she changes that.
    var interval: RemindInterval? = every(1, .hour)
    // Whether she does so before him.
    var isAnnFirst = false
    let edit: @Sendable (inout TaskDraft) -> Void
    // When he is reminded up to the fifth hour if he snoozed them for an hour, in minutes.
    let snoozed: [Int]
  }

  private static let races: [Race] = [
    Race(
      testDescription: "Turned on",
      interval: nil,
      edit: { $0.remindEvery = every(1, .hour) },
      snoozed: [130, 190, 250]
    ),
    Race(testDescription: "Turned off", edit: { $0.remindEvery = nil }, snoozed: [130]),
    Race(
      testDescription: "Made rarer",
      edit: { $0.remindEvery = every(2, .hour) },
      snoozed: [130, 250]
    ),
    Race(
      testDescription: "Made daily",
      edit: { $0.remindEvery = every(1, .day) },
      snoozed: [130]
    ),
    // A new due time takes the place of a snooze from before it.
    Race(
      testDescription: "Due later",
      edit: { $0.due = Due(at: minute(100)) },
      snoozed: [100, 160, 220, 280]
    ),
    Race(
      testDescription: "Due later before he does",
      isAnnFirst: true,
      edit: { $0.due = Due(at: minute(100)) },
      snoozed: [100, 130, 190, 250]
    ),
    Race(
      testDescription: "No longer reminded of when it is due",
      edit: { $0.notifyWhenDue = false },
      snoozed: [130]
    ),
  ]

  @Test(arguments: races, [NotificationAction.done, .inAnHour])
  func oneActsWhileTheOtherChangesTheReminders(
    race: Race,
    action: NotificationAction
  ) async throws {
    for isBenSyncedFirst in [false, true] {
      try await withNotifiedPhones { run in
        let (ann, ben) = (run.ann, run.ben)
        try ann.add("Dishes", to: .second, due: Due(at: minute(60))) { draft in
          draft.notifyWhenDone = true
          draft.remindEvery = race.interval
        }
        let dishes = try ann.task("Dishes").id
        #expect(try await run.server.settle(ann, ben) == [])
        #expect(try await run.heard(over: 60) == ["Ben: Dishes, 60"])

        ben.time.set(70 * 60)
        try ben.household.perform(action, on: dishes)
        ann.time.set(race.isAnnFirst ? 65 * 60 : 75 * 60)
        try ann.edit("Dishes", race.edit)
        #expect(try await run.heard(over: 30) == [])
        let order = isBenSyncedFirst ? [ben, ann] : [ann, ben]
        #expect(try await run.server.settle(order[0], order[1]) == [])
        var heard = try await run.heard()
        heard += try await run.heard(over: 210)
        let times = race.snoozed.map { "Ben: Dishes, \($0)" }
        #expect(heard == (action == .done ? [NotificationTests.done] : times))
      }
    }
  }

  // Ann's phone completes a task that Ben, whose phone hasn't heard, turns the reminders of on or off. Once one
  // of them puts it back, it goes on as he left it.
  @Test(arguments: [false, true])
  func puttingItBackGoesOnAsTheOtherLeftIt(isOn: Bool) async throws {
    try await withNotifiedPhones { run in
      let (ann, ben) = (run.ann, run.ben)
      let hourly = every(1, .hour)
      try ben.add("Dishes", to: .second, due: Due(at: minute(60))) { draft in
        draft.remindEvery = isOn ? nil : hourly
      }
      #expect(try await run.server.settle(ben, ann) == [])
      #expect(try await run.heard(over: 60) == ["Ben: Dishes, 60"])
      ann.time.set(70 * 60)
      try ann.complete("Dishes")
      ben.time.set(75 * 60)
      try ben.edit("Dishes") { $0.remindEvery = isOn ? hourly : nil }
      #expect(try await run.server.settle(ann, ben) == [])
      #expect(try await run.heard(over: 90) == [])

      ben.time.set(150 * 60)
      try ben.household.setCompleted(ben.task("Dishes").id, false)
      #expect(try await run.server.settle(ben, ann) == [])
      let times = isOn ? ["Ben: Dishes, 180", "Ben: Dishes, 240"] : []
      #expect(try await run.heard(over: 90) == times)
    }
  }

  // Each of Ann's and Ben's phones turns off a different one of what the interval goes on from, which leaves it with
  // nothing. The form shows it as off, and it stays off once the task has a reminder again.
  @Test func anIntervalLeftWithNothingToGoOnFromStaysOff() async throws {
    try await withNotifiedPhones { run in
      let (ann, ben) = (run.ann, run.ben)
      try ann.add("Dishes", to: .second, due: Due(at: minute(60))) { draft in
        draft.start = Due(at: minute(30))
        (draft.notifyWhenStarts, draft.remindEvery) = (true, every(1, .hour))
      }
      #expect(try await run.server.settle(ann, ben) == [])
      ann.time.set(10)
      try ann.edit("Dishes") { $0.notifyWhenStarts = false }
      ben.time.set(20)
      try ben.edit("Dishes") { $0.notifyWhenDue = false }
      #expect(try await run.server.settle(ann, ben) == [])
      #expect(try await run.heard(over: 180) == [])
      for phone in [ann, ben] {
        #expect(TaskDraft(try phone.task("Dishes"), for: .second).remindEvery == nil)
      }

      ben.time.set(181 * 60)
      try ben.edit("Dishes") { ($0.due, $0.notifyWhenDue) = (Due(at: minute(210)), true) }
      #expect(try await run.server.settle(ben, ann) == [])
      #expect(try await run.heard(over: 120) == ["Ben: Dishes, 210"])
      #expect(try ann.task("Dishes").remindEvery == nil)
    }
  }

  // Ben's phone has the build before these. It hears of them all the same, and leaves them on what it edits. The
  // one it sets "At another time" comes once.
  @Test func anOlderBuildSyncsAndGetsTheIntervalOnceUpdated() async throws {
    try await withNotifiedPhones { run in
      let (ann, ben) = (run.ann, run.ben)
      ben.link.hide([.task: [.remindEvery], .template: [.remindEvery]])
      // His phone can't match its feed, which holds a field it doesn't know.
      func settle() async throws {
        for phone in [ben, ann, ben] { #expect(await phone.sync() == .synced) }
      }
      try ann.add("Dishes", to: .second, due: Due(at: minute(60))) { draft in
        draft.remindEvery = every(1, .hour)
      }
      try await settle()
      #expect(try ben.task("Dishes").remindEvery == nil)
      ben.time.set(10)
      try ben.edit("Dishes") { ($0.note, $0.due) = ("Pans too", Due(at: minute(90))) }
      try ben.add("Trash", to: .second) { $0.notifyAt = milliseconds(minute(120)) }
      try await settle()
      let heard = try await run.heard(over: 210)
      #expect(
        heard == ["Ben: Dishes, 90", "Ben: Trash, 120", "Ben: Dishes, 150", "Ben: Dishes, 210"]
      )

      ben.link.hide([:])
      try ben.store.edit { edit in try SyncTables.reconcile(in: edit.db) }
      #expect(try await run.server.settle(ben, ann) == [])
      for phone in [ann, ben] {
        let dishes = try phone.task("Dishes")
        #expect(dishes.remindEvery == every(1, .hour) && dishes.note == "Pans too")
      }
    }
  }
}
