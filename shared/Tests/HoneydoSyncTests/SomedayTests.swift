import AppSync
import Foundation
import HoneydoSync
import Testing

// When a task is in Someday, as every phone works it out from the task's record alone.
struct SomedayTests {
  private static let owners = Install.owners.id
  private static let seconds = Install.seconds.id

  // What each of some writes at these minutes sets.
  private static func task(
    _ writes: (phone: UUID, minute: Int, values: [FieldName: FieldValue])...
  ) -> SyncRecord {
    var task = SyncRecord(type: .task, id: uuid("7A000000-0000-4000-8000-000000000001"))
    for write in writes {
      let clock = SyncClock(time: time(write.minute), counter: 0, phone: write.phone)
      task.merge(write.values.mapValues { SyncField($0, clock: clock) })
    }
    return task
  }

  private static let weekly: FieldValue =
    RepeatRule(every: 1, .done(.week), zone: "America/Los_Angeles").value
  private static let interval: FieldValue =
    RemindInterval(every: 1, .day, zone: "America/Los_Angeles").value
  private static let pick: FieldValue =
    Pick(
      template: uuid("7A000000-0000-4000-8000-000000000002"),
      every: 1,
      .week,
      zone: "America/Los_Angeles"
    )
    .value

  @Test func holdsATaskThatSomeonePutThere() {
    #expect(!Self.task((Self.owners, 0, [.title: .string("Dishes")])).isSomeday)
    #expect(Self.task((Self.owners, 0, [.someday: .bool(true)])).isSomeday)
    #expect(!Self.task((Self.owners, 0, [.someday: .bool(false)])).isSomeday)
  }

  // Whichever came first, and whether or not its person had heard of the other.
  @Test(
    arguments: [
      (.start, .string("2026-12-25")), (.due, .integer(time(60))), (.repeats, weekly),
      (.repeats, pick), (.notifyAt, .integer(time(60))), (.snoozedUntil, .integer(time(60))),
    ] as [(FieldName, FieldValue)],
    [10, 30]
  )
  func aDateWins(_ date: (field: FieldName, value: FieldValue), at minute: Int) {
    let task = Self.task(
      (Self.owners, 20, [.someday: .bool(true)]),
      (Self.seconds, minute, [date.field: date.value])
    )
    #expect(task.isTimed)
    #expect(!task.isSomeday)
  }

  // With none of those, nothing begins it.
  @Test(arguments: [interval, .null], [10, 30])
  func anIntervalAloneIsNoDate(_ interval: FieldValue, at minute: Int) {
    let task = Self.task(
      (Self.owners, 20, [.someday: .bool(true)]),
      (Self.seconds, minute, [.remindEvery: interval])
    )
    #expect(!task.isTimed)
    #expect(task.isSomeday)
  }

  // A date that was taken away before someone put the task there isn't missed.
  @Test(arguments: [.start, .due, .repeats, .notifyAt] as [FieldName])
  func takingADateAwayLaterDoesNotSendItBack(_ field: FieldName) {
    let before = Self.task(
      (Self.seconds, 10, [field: .null]),
      (Self.owners, 20, [.someday: .bool(true)])
    )
    #expect(!before.isTimed)
    #expect(before.isSomeday)
    let after = Self.task(
      (Self.owners, 20, [.someday: .bool(true)]),
      (Self.seconds, 30, [field: .null])
    )
    #expect(!after.isTimed)
    #expect(!after.isSomeday)
  }

  // Assigning a task sets each way to notify anew, which takes no date away. Hiding it then names its person
  // again, and assigning it from a phone that knows it to be there writes no time.
  @Test func stayingThereWhenAssigned() {
    var task = Self.task(
      (Self.owners, 20, [.someday: .bool(true)]),
      (
        Self.seconds, 30,
        [
          .list: .id(Person.owner.id), .assignedBy: .id(Person.second.id), .notifyAt: .null,
          .remindEvery: .null, .notifyNow: .bool(false), .snoozedUntil: .null,
        ]
      )
    )
    #expect(task.isSomeday)
    let clock = SyncClock(time: time(40), counter: 0, phone: Self.owners)
    task.merge([.assignedBy: SyncField(.id(Person.owner.id), clock: clock)])
    #expect(task.isSomeday)
    task.merge([.notifyNow: SyncField(.bool(true), clock: clock)])
    #expect(task.isSomeday)
  }

  // One in a project goes where that does, and comes onto the list once it leaves it.
  @Test(arguments: [10, 30])
  func aProjectWins(at minute: Int) {
    let project = uuid("7A000000-0000-4000-8000-000000000003")
    var task = Self.task(
      (Self.owners, 20, [.someday: .bool(true)]),
      (Self.seconds, minute, [.project: .id(project)])
    )
    #expect(!task.isSomeday)
    task.merge([
      .project: SyncField(.null, clock: SyncClock(time: time(40), counter: 0, phone: Self.seconds))
    ])
    #expect(!task.isSomeday)
  }

  // Its own dates count for nothing in one.
  @Test func aTaskInAProjectIsNotTimed() {
    let project = uuid("7A000000-0000-4000-8000-000000000003")
    let task = Self.task(
      (Self.owners, 20, [.project: .id(project), .due: .string("2026-12-25")])
    )
    #expect(!task.isTimed)
  }
}
