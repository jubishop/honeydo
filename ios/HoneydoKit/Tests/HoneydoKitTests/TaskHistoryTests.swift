import AppSync
import AppSyncPhone
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

// Every day, moving on when one is missed.
private let daily = RepeatRule(
  every: 1,
  .schedule(.any, missed: .move),
  zone: "America/Los_Angeles"
)

extension Household {
  // Adds "Routine", a daily task of Alex's own with these items, due today.
  fileprivate func addRoutine(
    _ items: String...,
    repeats rule: RepeatRule = daily,
    hasOnlyAStart: Bool = false
  ) throws {
    var draft = TaskDraft(list: .owner)
    draft.title = "Routine"
    draft.checklist = items.map { TaskDraft.Item(text: $0) }
    let today = Due.day(Day(now, in: losAngeles))
    (draft.start, draft.due) = hasOnlyAStart ? (today, nil) : (nil, today)
    draft.repeats = rule
    try add(draft)
  }

  fileprivate func check(_ texts: String...) throws {
    for text in texts {
      let task = try task("Routine")
      let item = try #require(task.checklist.first { $0.text == text }, "No item \(text)")
      try setChecked(item.id, of: task.id, true)
    }
  }

  fileprivate func complete(_ completed: Bool = true) throws {
    try setCompleted(task("Routine").id, completed)
  }

  // Each entry of the history, from the latest: its day, and "missed" for one that nobody finished, then
  // its items, the checked ones marked.
  fileprivate func history() throws -> [String] {
    try task("Routine").history(in: losAngeles)
      .map { entry in
        let day = Day(entry.date, in: losAngeles).day
        let items = entry.items.map { $0.isChecked ? "\($0.text) *" : $0.text }
        return ([entry.isFinished ? "\(day)" : "\(day) missed"] + items).joined(separator: ", ")
      }
  }
}

// What the history of a repeating task with a checklist tells. It is Friday, December 25, 2026, at noon.
struct TaskHistoryTests {
  @Test(arguments: [false, true])
  func eachTimeDoneListsItsItems(hasOnlyAStart: Bool) throws {
    try withHousehold { household, time in
      try household.addRoutine("Floss", "Stretch", "Read", hasOnlyAStart: hasOnlyAStart)
      try household.check("Read", "Floss")
      #expect(try household.history().isEmpty && household.task("Routine").historyLabel == nil)
      try household.complete()
      let first = "25, Floss *, Stretch, Read *"
      #expect(try household.history() == [first])
      let entry = try #require(try household.task("Routine").history(in: losAngeles).first)
      #expect(entry.countLabel == "2 of 3" && entry.date == noon)

      // What becomes of the items later changes nothing of it.
      time.advance(by: 24 * hour)
      try household.edit("Routine") { draft in
        draft.checklist = [draft.checklist[2], TaskDraft.Item(text: "Walk"), draft.checklist[0]]
        draft.checklist[0].text = "Read a book"
      }
      #expect(try household.history() == [first])
      try household.check("Walk")
      try household.complete()
      #expect(try household.history() == ["26, Read a book, Walk *, Floss", first])

      // One with nothing checked off lists its items too.
      time.advance(by: 24 * hour)
      try household.complete()
      let last = "27, Read a book, Walk, Floss"
      #expect(try household.history().first == last)
      try household.complete(false)
      #expect(try household.history() == ["26, Read a book, Walk *, Floss", first])
      #expect(try household.task("Routine").historyLabel == "Done 2 times")
    }
  }

  // Nothing writes it as the turn makes way, and each of these edits would lose what tells of it.
  @Test(arguments: ["check", "reword", "remove", "date", "list", "no repeat", "done", "delete"])
  func aTurnThatMadeWayShowsAsNotFinished(edit: String) throws {
    try withHousehold { household, time in
      try household.addRoutine("Floss", "Stretch")
      try household.check("Floss")
      time.advance(by: 24 * hour)
      let missed = "25 missed, Floss *, Stretch"
      let before = try household.record("Routine")
      #expect(try household.history() == [missed])
      #expect(try household.task("Routine").historyLabel == "Done 0 times")
      #expect(before.fields[.itemHistory] == nil)

      let later = try day("2026-12-28")
      switch edit {
      case "check": try household.check("Floss")
      case "reword": try household.edit("Routine") { $0.checklist[0].text = "Floss twice" }
      case "remove": try household.edit("Routine") { $0.checklist.removeFirst() }
      case "date": try household.edit("Routine") { $0.due = .day(later) }
      case "list": try household.edit("Routine") { $0.list = .second }
      case "no repeat": try household.edit("Routine") { $0.repeats = nil }
      case "done": try household.complete()
      default: try household.deleteTurn(household.task("Routine").id)
      }
      let done = edit == "done" ? ["26, Floss, Stretch"] : []
      #expect(try household.history() == done + [missed])
      #expect(try household.task("Routine").timesDone.count == done.count)
      #expect(try household.record("Routine").itemHistory?.keys.first == .missed(day("2026-12-25")))
    }
  }

  // Its check still tells of the turn that made way, under a text that another item had then.
  @Test func anItemThatTakesTheTextOfAnotherChangesNoEarlierEntry() throws {
    try withHousehold { household, time in
      try household.addRoutine("Floss", "Read")
      try household.check("Read")
      time.advance(by: 24 * hour)
      try household.edit("Routine") { draft in
        draft.checklist.removeFirst()
        draft.checklist[0].text = "Floss"
      }
      #expect(try household.history() == ["25 missed, Floss, Read *"])
    }
  }

  // Each day's checks are its own, and a day with none isn't listed.
  @Test func everyMissedTurnListsItsOwnItems() throws {
    try withHousehold { household, time in
      try household.addRoutine("Floss", "Stretch", "Read")
      try household.check("Floss", "Stretch")
      time.advance(by: 24 * hour)
      try household.check("Stretch", "Read")
      time.advance(by: 48 * hour)
      let missed = ["26 missed, Floss, Stretch *, Read *", "25 missed, Floss *, Stretch *, Read"]
      #expect(try household.history() == missed)
      try household.check("Read")
      try household.complete()
      #expect(try household.history() == ["28, Floss, Stretch, Read *"] + missed)
      try household.complete(false)
      #expect(try household.history() == missed)
      #expect(try household.task("Routine").historyLabel == "Done 0 times")
    }
  }

  // The turn that was done has made way by then, and what was checked early for the next isn't its own.
  @Test func puttingBackATurnThatMadeWaySinceTakesOutItsEntry() throws {
    try withHousehold { household, time in
      try household.addRoutine("Floss", "Stretch", "Read")
      try household.check("Floss")
      try household.complete()
      try household.check("Stretch")
      time.advance(by: 24 * hour)
      try household.check("Read")
      try household.complete(false)
      #expect(try household.history().isEmpty)
      let items = try household.task("Routine").checklist
      #expect(items.map(\.isChecked) == [false, true, true])
      time.advance(by: 24 * hour)
      #expect(try household.history() == ["26 missed, Floss, Stretch *, Read *"])
    }
  }

  // The other choices for a missed turn never have one make way.
  @Test(arguments: [RepeatRule.Missed.keep, .every])
  func aTurnStillToDoIsNotInTheHistory(missed: RepeatRule.Missed) throws {
    var rule = daily
    rule.basis = .schedule(.any, missed: missed)
    try withHousehold { household, time in
      try household.addRoutine("Floss", "Stretch", repeats: rule)
      try household.check("Floss")
      time.advance(by: 48 * hour)
      #expect(try household.history().isEmpty)
      try household.complete()
      #expect(try household.history() == ["27, Floss *, Stretch"])
    }
  }

  @Test func deletingATurnAddsNothing() throws {
    try withHousehold { household, _ in
      try household.addRoutine("Floss", "Stretch")
      try household.check("Floss")
      try household.deleteTurn(household.task("Routine").id)
      #expect(try household.history().isEmpty)
      #expect(try household.record("Routine").fields[.itemHistory] == nil)
    }
  }

  // As from a build whose entries hold more than this one knows. Its times still show.
  @Test func leavesAnItemHistoryItCannotReadAlone() throws {
    try withHousehold { household, time in
      try household.addRoutine("Floss", "Stretch")
      let newer = FieldValue.object(["texts": .array([]), "projects": .array([])])
      let id = try household.task("Routine").id
      try household.store.edit { $0.write(.task, id, [.itemHistory: newer]) }
      try household.check("Floss")
      try household.complete()
      time.advance(by: 24 * hour)
      try household.check("Stretch")
      try household.complete()
      try household.complete(false)
      #expect(try household.record("Routine").value(.itemHistory) == newer)
      #expect(try household.history() == ["25"])
    }
  }

  private func day(_ text: String) throws -> Day { try #require(Day(text)) }
}
