import AppSync
import Foundation
import HoneydoSync
import Testing

struct HistoryTests {
  private static let turn = Turn(
    start: .time(time(-60)),
    due: Day("2026-12-22").map(Due.day),
    notifyAt: time(30),
    movedFrom: Day("2026-12-21"),
    usual: [.start: .null, .due: .integer(time(20)), .notifyAt: .integer(time(10))]
  )

  @Test func readsAsItWasWritten() {
    var history = History()
    #expect(History(history.value) == history)
    history.add(
      time(1),
      undo: History.Undo(
        turn: Self.turn,
        position: "5",
        completer: .second,
        checked: [Install.owners.id, Install.seconds.id]
      )
    )
    history.add(time(2), undo: History.Undo(turn: Turn(), checked: []))
    history.add(time(3), undo: History.Undo(turn: Turn()))
    #expect(History(history.value) == history)
    #expect(history.done == [time(1), time(2), time(3)])
  }

  // The latest first, each with the dates it had.
  @Test func takesOutTheLatestTime() {
    var history = History()
    let undos = (1...12)
      .map { History.Undo(turn: Turn(due: .time(time($0))), position: "\($0)1") }
    for (index, undo) in undos.enumerated() { history.add(time(index), undo: undo) }
    for undo in undos.reversed().prefix(10) { #expect(history.removeLast() == undo) }
    // It knows the dates of only the last ten.
    #expect(history.done == [time(0), time(1)])
    #expect(history.removeLast() == nil)
    #expect(history.done == [time(0)])
    #expect(history.removeLast() == nil && history.removeLast() == nil)
    #expect(history == History())
  }

  // The whole field goes with each one, so it has to stay far below what a push may hold, with a full
  // checklist too.
  @Test func tenYearsOfDailyTimesFitInAPush() throws {
    var history = History()
    let checked = Set((0..<SyncLimits.checklist).map { _ in UUID() })
    for day in 0..<3_653 {
      history.add(
        time(day * 1_440),
        undo: History.Undo(
          turn: Self.turn,
          position: String(repeating: "9", count: 100),
          completer: .owner,
          checked: checked
        )
      )
    }
    let size = try JSONEncoder().encode(JSONValue(history.value)).count
    #expect(size < SyncLimits.pushBytes / 8)
  }

  // An older build completes a repeating task as an ordinary one, which is one more time.
  @Test func countsWhatAnOlderBuildCompleted() {
    var task = SyncRecord(type: .task, id: UUID())
    #expect(task.timesDone == 0)
    var history = History()
    history.add(time(1), undo: History.Undo(turn: Turn()))
    let clock = SyncClock(time: time(1), counter: 0, phone: Install.owners.id)
    task.fields[.history] = SyncField(history.value, clock: clock)
    #expect(task.timesDone == 1)
    task.fields[.completedAt] = SyncField(.integer(time(2)), clock: clock)
    #expect(task.timesDone == 2)
  }

  // Only a name from the same write as the time says who did it, whichever field has the last time.
  @Test func namesWhoDidItTheLastTime() {
    var task = SyncRecord(type: .task, id: UUID())
    func write(_ minute: Int, _ values: [FieldName: FieldValue]) {
      let clock = SyncClock(time: time(minute), counter: 0, phone: Install.owners.id)
      task.merge(values.mapValues { SyncField($0, clock: clock) })
    }
    var history = History()
    history.add(time(1), undo: History.Undo(turn: Turn()))
    #expect(task.completer == nil)
    write(1, [.history: history.value, .completedBy: .id(Person.second.id), .completedAt: .null])
    #expect(task.completer == .second)
    // Deleting the next turn completes nothing.
    write(2, [.completedAt: .null])
    #expect(task.completer == .second)
    // An older build completes it, and another person, on a build that knows names, does it over.
    write(3, [.completedAt: .integer(time(3))])
    #expect(task.completer == nil)
    write(4, [.completedAt: .integer(time(4)), .completedBy: .id(Person.owner.id)])
    #expect(task.completer == .owner)
    // An older build puts it back.
    write(5, [.completedAt: .null, .history: History().value])
    #expect(task.completer == nil)
  }

  // As for who did it, whether an older build deletes the task or puts it back.
  @Test func namesWhoDeletedIt() {
    var phone = Phone(install: .owners)
    let task = UUID()
    func deleter() -> Person? { phone.tasks[task]?.deleter }
    phone.add(task, "Dishes", at: 0)
    #expect(deleter() == nil)
    phone.delete(task, at: 1)
    #expect(deleter() == .owner)
    phone.restore(task, at: 2)
    #expect(deleter() == nil)
    phone.write(task, at: 3, [.deleted: .bool(true)])
    #expect(deleter() == nil)
  }
}
