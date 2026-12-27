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
    history.add(time(1), undo: History.Undo(turn: Self.turn, position: "5"))
    history.add(time(2), undo: History.Undo(turn: Turn()))
    #expect(History(history.value) == history)
    #expect(history.done == [time(1), time(2)])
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

  // The whole field goes with each one, so it has to stay far below what a push may hold.
  @Test func tenYearsOfDailyTimesFitInAPush() throws {
    var history = History()
    for day in 0..<3_653 {
      history.add(
        time(day * 1_440),
        undo: History.Undo(turn: Self.turn, position: String(repeating: "9", count: 100))
      )
    }
    let size = try JSONEncoder().encode(JSONValue(history.value)).count
    #expect(size < SyncLimits.pushBytes / 16)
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
}
