import AppSync
import AppSyncPhone
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

extension TaskDraft {
  // Replaces the checklist's texts, keeping the items whose texts stay.
  fileprivate mutating func list(_ texts: String...) {
    checklist = texts.map { text in checklist.first { $0.text == text } ?? Item(text: text) }
  }

  fileprivate mutating func reword(_ text: String, to other: String) {
    for index in checklist.indices where checklist[index].text == text {
      checklist[index].text = other
    }
  }
}

extension Household {
  // Adds "Pack", a task of Alex's own with these items.
  fileprivate func addPacking(_ items: String..., repeats: RepeatRule? = nil) throws {
    var draft = TaskDraft(list: .owner)
    draft.title = "Pack"
    draft.checklist = items.map { TaskDraft.Item(text: $0) }
    if let repeats {
      draft.due = .day(try #require(Day("2026-12-22")))
      draft.repeats = repeats
    }
    try add(draft)
  }

  // The items of "Pack", the checked ones marked.
  fileprivate func packing() throws -> [String] {
    try task("Pack").checklist.map { $0.isChecked ? "\($0.text) *" : $0.text }
  }

  fileprivate func item(_ text: String) throws -> ChecklistItem {
    try #require(try task("Pack").checklist.first { $0.text == text }, "No item \(text)")
  }

  fileprivate func check(_ text: String, _ checked: Bool = true) throws {
    try setChecked(item(text).id, of: task("Pack").id, checked)
  }

  // Has a write to the items of "Pack", which removes this one, arrive from Sam's phone, made a moment from
  // now.
  fileprivate func receive(
    _ writes: [UUID: [FieldName: FieldValue]],
    removing removed: UUID
  ) throws {
    let clock = SyncClock(time: milliseconds(now + 1), counter: 0, phone: UUID())
    var items = writes.mapValues { fields in
      SyncItem.held(fields.mapValues { SyncField($0, clock: clock) })
    }
    items[removed] = .removed(clock)
    let field = SyncField(.items(items), clock: clock)
    try store.receive([
      SyncRecord(type: .task, id: task("Pack").id, fields: [.checklist: field])
    ])
  }

  // The items' fields that an edit just wrote, by the items' texts.
  fileprivate func latestItemFields() throws -> [String: Set<FieldName>] {
    let items = try record("Pack").items(.checklist)
    let latest = items.values.flatMap { $0.fields.values.map(\.clock) }.max()
    var written: [String: Set<FieldName>] = [:]
    for item in items.values {
      let fields = Set(item.fields.filter { $0.value.clock == latest }.keys)
      if !fields.isEmpty { written[item.string(.text)] = fields }
    }
    return written
  }
}

// What each action writes to a checklist, on a phone that Alex uses.
struct ChecklistTests {
  @Test func addsATaskWithAChecklist() throws {
    try withHousehold { household, _ in
      try household.add("Dishes")
      #expect(try household.task("Dishes").checklistLabel == nil)
      #expect(try household.record("Dishes").fields[.checklist] == nil)

      try household.addPacking(" Passports ", "", "Chargers", "  ", "Towels")
      #expect(try household.packing() == ["Passports", "Chargers", "Towels"])
      #expect(try household.task("Pack").checklistLabel == "0 of 3")
      // An item is unchecked until someone checks it off.
      let fields: Set<FieldName> = [.text, .position]
      #expect(
        try household.latestItemFields()
          == ["Passports": fields, "Chargers": fields, "Towels": fields]
      )
    }
  }

  @Test func refusesAnItemThatIsTooLong() throws {
    try withHousehold { household, _ in
      try household.addPacking(String(repeating: "a", count: 200))
      #expect(throws: Household.Failure.invalidItem) {
        try household.edit("Pack") { $0.list(String(repeating: "a", count: 201)) }
      }
      #expect(try household.packing() == [String(repeating: "a", count: 200)])
    }
  }

  // The task stays open once every item is checked off, and completing it and putting it back leave the
  // checks alone.
  @Test func checkingItemsOffLeavesTheTaskAlone() throws {
    try withHousehold { household, _ in
      try household.addPacking("Passports", "Chargers")
      try household.check("Chargers")
      #expect(try household.latestItemFields() == ["Chargers": [.done]])
      #expect(try household.packing() == ["Passports", "Chargers *"])
      #expect(try household.task("Pack").checklistLabel == "1 of 2")
      let id = try household.task("Pack").id
      for completed in [true, false] {
        try household.setCompleted(id, completed)
        #expect(try household.packing() == ["Passports", "Chargers *"])
      }
      try household.check("Passports")
      #expect(try household.task("Pack").checklistLabel == "2 of 2")
      #expect(try household.open(.owner) == ["Pack"])
      try household.check("Passports", false)
      #expect(try household.packing() == ["Passports", "Chargers *"])

      // A second tap, or one on something gone.
      let before = try household.record("Pack")
      try household.check("Chargers")
      #expect(try household.record("Pack") == before)
      #expect(throws: Household.Failure.missingItem) {
        try household.setChecked(UUID(), of: id, true)
      }
      let item = try household.item("Chargers").id
      try household.delete(id)
      #expect(throws: Household.Failure.missing) {
        try household.setChecked(item, of: id, false)
      }
    }
  }

  // Either person can, on a task of the other's own.
  @Test func changesTheChecklistOfATaskOnTheOtherList() throws {
    try withHousehold { household, _ in
      try household.receiveSams("Pack")
      try household.edit("Pack") { $0.list("Passports", "Chargers") }
      try household.check("Passports")
      #expect(try household.packing() == ["Passports *", "Chargers"])
      try household.edit("Pack") { $0.list("Chargers") }
      #expect(try household.packing() == ["Chargers"])
      #expect(try household.task("Pack").list == .second)
    }
  }

  // Each writes only what it changes.
  @Test func editsAChecklist() throws {
    try withHousehold { household, time in
      try household.addPacking("Passports", "Chargers", "Towels")
      try household.check("Chargers")
      func edit(
        _ change: (inout TaskDraft) -> Void,
        becomes items: [String],
        writing fields: [String: Set<FieldName>]
      ) throws {
        time.advance(by: 60)
        try household.edit("Pack", change)
        #expect(try household.packing() == items)
        #expect(try household.latestItemFields() == fields)
      }
      try edit(
        { $0.reword("Chargers", to: "Both chargers") },
        becomes: ["Passports", "Both chargers *", "Towels"],
        writing: ["Both chargers": [.text]]
      )
      try edit(
        { $0.list("Towels", "Passports", "Both chargers") },
        becomes: ["Towels", "Passports", "Both chargers *"],
        writing: ["Towels": [.position]]
      )
      try edit(
        { $0.list("Towels", "Sunscreen", "Snacks", "Passports", "Both chargers", "Hats") },
        becomes: ["Towels", "Sunscreen", "Snacks", "Passports", "Both chargers *", "Hats"],
        writing: [
          "Sunscreen": [.text, .position], "Snacks": [.text, .position],
          "Hats": [.text, .position],
        ]
      )
      // Emptying an item removes it, as the button does.
      try household.edit("Pack") {
        $0.list("Towels", "Snacks", "Passports", "Both chargers", "Hats")
        $0.reword("Hats", to: " ")
      }
      #expect(try household.packing() == ["Towels", "Snacks", "Passports", "Both chargers *"])
      #expect(try household.record("Pack").items(.checklist).count == 4)

      let before = try household.record("Pack")
      try household.edit("Pack") { $0.checklist.append(TaskDraft.Item()) }
      #expect(try household.record("Pack") == before)
    }
  }

  // Whatever order the form leaves, the list shows, with no more items written than moved.
  @Test func givesAnyOrder() throws {
    var random = SplitMix64(seed: 11)
    try withHousehold { household, time in
      try household.addPacking("A", "B", "C", "D", "E", "F", "G")
      for _ in 0..<40 {
        time.advance(by: 1)
        var texts = try household.packing()
        let moved = texts.remove(at: Int.random(in: 0..<7, using: &random))
        texts.insert(moved, at: Int.random(in: 0...6, using: &random))
        let before = try household.packing()
        try household.edit("Pack") { draft in
          draft.checklist = texts.compactMap { text in
            draft.checklist.first { $0.text == text }
          }
        }
        #expect(try household.packing() == texts)
        #expect(try household.latestItemFields().count == 1 || texts == before)
        texts.shuffle(using: &random)
        try household.edit("Pack") { draft in
          draft.checklist = texts.compactMap { text in
            draft.checklist.first { $0.text == text }
          }
        }
        #expect(try household.packing() == texts)
      }
    }
  }

  // Two items that got one place, or none, leave no room between them.
  @Test func itemsWithNoRoomBetweenThemAllGetNewPlaces() throws {
    try withHousehold { household, _ in
      let clock = SyncClock(time: milliseconds(noon) - 1, counter: 0, phone: UUID())
      let items = ["A", "B", "C"]
        .map { text in
          let fields: [FieldName: FieldValue] = [.text: .string(text), .position: .string("5")]
          return (UUID(), SyncItem.held(fields.mapValues { SyncField($0, clock: clock) }))
        }
      try household.receiveAssigned(
        "Pack",
        [.checklist: .items(Dictionary(uniqueKeysWithValues: items))]
      )
      var texts = try household.packing()
      texts.insert("D", at: 1)
      try household.edit("Pack") { $0.checklist.insert(TaskDraft.Item(text: "D"), at: 1) }
      #expect(try household.packing() == texts)
      let places = try household.record("Pack").items(.checklist).values
        .map { $0.string(.position) }
      #expect(Set(places).count == 4)
    }
  }

  // Sam checked an item off, reworded another, removed one, moved one, and added one while the form was
  // open. Saving it undoes none of that.
  @Test func savingKeepsWhatAnotherPhoneChangedMeanwhile() throws {
    try withHousehold { household, _ in
      try household.addPacking("Passports", "Chargers", "Towels", "Snacks", "Hats")
      let task = try household.task("Pack")
      let opened = try household.draft(of: task)
      let ids = Dictionary(uniqueKeysWithValues: task.checklist.map { ($0.text, $0.id) })
      func id(_ text: String) throws -> UUID { try #require(ids[text]) }
      let hats = try id("Hats")
      let place = try household.record("Pack").items(.checklist)[hats]?.string(.position)
      let below = try #require(place) + "5"
      try household.receive(
        [
          id("Passports"): [.done: .bool(true)], id("Chargers"): [.text: .string("Both chargers")],
          hats: [.position: .string("0001")],
          UUID(): [.text: .string("Sunscreen"), .position: .string(below)],
        ],
        removing: id("Towels")
      )
      let others = ["Hats", "Passports *", "Both chargers", "Snacks", "Sunscreen"]
      #expect(try household.packing() == others)

      var draft = opened
      draft.reword("Snacks", to: "Snacks for the car")
      draft.reword("Towels", to: "Beach towels")
      draft.checklist.append(TaskDraft.Item(text: "Books"))
      try household.save(draft, over: opened, to: task.id)
      #expect(
        try household.packing()
          == ["Hats", "Passports *", "Both chargers", "Snacks for the car", "Sunscreen", "Books"]
      )
    }
  }

  // Checking off the task, or skipping this turn, clears the checks for the next one. Putting it back
  // restores those it had each time.
  @Test func eachTurnOfARepeatingTaskStartsUnchecked() throws {
    let rule = RepeatRule(every: 1, .schedule(.any, missed: .every), zone: "America/Los_Angeles")
    try withHousehold { household, _ in
      try household.addPacking("Passports", "Chargers", "Towels", repeats: rule)
      let id = try household.task("Pack").id
      let none = ["Passports", "Chargers", "Towels"]
      let first = ["Passports *", "Chargers", "Towels *"]
      let second = ["Passports", "Chargers *", "Towels"]
      try household.check("Passports")
      try household.check("Towels")
      try household.setCompleted(id, true)
      #expect(try household.packing() == none)
      try household.check("Chargers")
      try household.setCompleted(id, true)
      #expect(try household.packing() == none)
      try household.setCompleted(id, true)
      try household.check("Towels")
      try household.skip(household.task("Pack"))
      #expect(try household.packing() == none)

      try household.check("Passports")
      for checks in [none, second, first] {
        try household.setCompleted(id, false)
        #expect(try household.packing() == checks)
      }
      #expect(try household.task("Pack").timesDone.isEmpty)
    }
  }

  // A turn done before the task had a checklist, or by a build from before them, says nothing of checks.
  @Test func puttingBackATurnWithNoChecksKeptLeavesThem() throws {
    let rule = RepeatRule(every: 1, .done(.day), zone: "America/Los_Angeles")
    try withHousehold { household, _ in
      try household.addPacking(repeats: rule)
      let id = try household.task("Pack").id
      try household.setCompleted(id, true)
      try household.edit("Pack") { $0.list("Passports", "Chargers") }
      try household.check("Passports")
      try household.setCompleted(id, false)
      #expect(try household.task("Pack").timesDone.isEmpty)
      #expect(try household.packing() == ["Passports *", "Chargers"])
    }
  }

  private static let daily = RepeatRule(
    every: 1,
    .schedule(.any, missed: .move),
    zone: "America/Los_Angeles"
  )

  // It makes way with no edit, and only the checks made since then count.
  @Test(arguments: [false, true])
  func theTurnAfterAMissedOneStartsUnchecked(hasOnlyAStart: Bool) throws {
    try withHousehold { household, time in
      try household.addPacking("Passports", "Chargers", repeats: Self.daily)
      if hasOnlyAStart {
        try household.edit("Pack") { ($0.start, $0.due) = (.day(Day(noon, in: losAngeles)), nil) }
      }
      try household.check("Passports")
      #expect(try household.packing() == ["Passports *", "Chargers"])
      let turn = try household.task("Pack").turn
      time.advance(by: 24 * hour)
      #expect(try household.task("Pack").turn != turn)
      #expect(try household.packing() == ["Passports", "Chargers"])
      #expect(try household.task("Pack").checklistLabel == "0 of 2")

      try household.check("Passports")
      try household.check("Chargers")
      try household.check("Chargers", false)
      #expect(try household.packing() == ["Passports *", "Chargers"])
      time.advance(by: 24 * hour)
      #expect(try household.packing() == ["Passports", "Chargers"])
      #expect(try household.task("Pack").timesDone.isEmpty)
    }
  }

  // The turn that they were made for is still to do.
  @Test(arguments: [RepeatRule.Missed.keep, .every])
  func aMissedTurnThatStaysKeepsItsChecks(missed: RepeatRule.Missed) throws {
    var rule = Self.daily
    rule.basis = .schedule(.any, missed: missed)
    try withHousehold { household, time in
      try household.addPacking("Passports", "Chargers", repeats: rule)
      try household.check("Passports")
      time.advance(by: 24 * hour)
      #expect(try household.packing() == ["Passports *", "Chargers"])
    }
  }

  @Test func checksMadeBeforeATurnStartsStayForIt() throws {
    try withHousehold { household, time in
      try household.addPacking("Passports", "Chargers", repeats: Self.daily)
      try household.setCompleted(household.task("Pack").id, true)
      try household.check("Passports")
      time.advance(by: 24 * hour)
      #expect(try household.packing() == ["Passports *", "Chargers"])
      time.advance(by: 24 * hour)
      #expect(try household.packing() == ["Passports", "Chargers"])
    }
  }

  // Each writes the dates of the turn that the form shows, after which the checks of the missed one would
  // count again.
  @Test(arguments: ["date", "repeat", "no repeat", "list"])
  func anEditToAMovedTurnLeavesOnlyItsChecks(change: String) throws {
    try withHousehold { household, time in
      try household.addPacking("Passports", "Chargers", "Towels", repeats: Self.daily)
      try household.check("Passports")
      try household.check("Towels")
      time.advance(by: 24 * hour)
      try household.check("Chargers")
      try household.edit("Pack") { draft in
        switch change {
        case "date": draft.due = .day(Day(noon + 72 * hour, in: losAngeles))
        case "repeat": draft.repeats?.every = 2
        case "no repeat": draft.repeats = nil
        default: draft.list = .second
        }
        draft.list("Passports", "Chargers", "Hats")
      }
      #expect(try household.packing() == ["Passports", "Chargers *", "Hats"])
    }
  }

  @Test func puttingBackRestoresOnlyTheChecksOfThatTurn() throws {
    try withHousehold { household, time in
      try household.addPacking("Passports", "Chargers", "Towels", repeats: Self.daily)
      let id = try household.task("Pack").id
      try household.check("Passports")
      time.advance(by: 24 * hour)
      try household.check("Chargers")
      for _ in 0..<2 {
        try household.setCompleted(id, true)
        #expect(try household.packing() == ["Passports", "Chargers", "Towels"])
        try household.setCompleted(id, false)
        #expect(try household.packing() == ["Passports", "Chargers *", "Towels"])
      }

      // Put back the day after, it is one more missed turn that made way, and the checks are of the next.
      try household.setCompleted(id, true)
      try household.check("Passports")
      time.advance(by: 24 * hour)
      try household.check("Towels")
      try household.setCompleted(id, false)
      #expect(try household.task("Pack").timesDone.isEmpty)
      #expect(try household.packing() == ["Passports *", "Chargers", "Towels *"])
    }
  }
}

// The checklist in the form and beneath its task, on a phone that Alex uses.
@MainActor
struct ChecklistFormTests {
  // The row typed in goes to the next item, so the keyboard never moves.
  @Test func returnStartsTheNextItemAndEndsAtAnEmptyOne() throws {
    try withHousehold { household, _ in
      let form = form(household)
      let row = try #require(form.addItem())
      #expect(form.addItem() == row)
      #expect(!form.hasChanges)
      #expect(form.splitLines("Passports\n", inRow: row))
      #expect(form.checklist.map(\.text) == ["Passports", ""])
      #expect(form.checklist.last?.row == row)
      #expect(!form.splitLines("\n", inRow: row))
      #expect(form.checklist.map(\.text) == ["Passports", ""])
      #expect(form.checklist.last?.row == row)
      // Between two others, with letters typed before the form caught up with Return.
      form.setText(inRow: row, to: "Towels")
      let first = try #require(form.checklist.first?.row)
      #expect(form.splitLines("Passports\nCh", inRow: first))
      form.setText(inRow: first, to: form.text(inRow: first) + "argers")
      #expect(form.checklist.map(\.text) == ["Passports", "Chargers", "Towels"])
      #expect(form.checklist[1].row == first)
      #expect(Set(form.checklist.map(\.row)).count == 3)
    }
  }

  // What follows the cursor goes along to the next item, though it is only a space.
  @Test func returnWithinAnItemTakesTheRestToTheNext() throws {
    try withHousehold { household, _ in
      let form = form(household)
      let row = try #require(form.addItem())
      #expect(form.splitLines("Passports\n", before: " ", inRow: row))
      #expect(form.checklist.map(\.text) == ["Passports", " "])
      #expect(form.splitLines("Chargers \n", before: "Towels", inRow: row))
      #expect(form.checklist.map(\.text) == ["Passports", "Chargers ", "Towels"])
      // Before the whole item, it starts nothing.
      #expect(form.splitLines("\n", before: "Towels", inRow: row))
      #expect(form.splitLines("One\nTwo ", before: "Towels", inRow: row))
      #expect(form.splitLines("Three\n ", before: "Two Towels", inRow: row))
      let texts = ["Passports", "Chargers ", "One", "Three", "Two Towels"]
      #expect(form.checklist.map(\.text) == texts)
      #expect(form.checklist.last?.row == row)
    }
  }

  // A saved item stays the one that Return ends, though the next takes its row.
  @Test func returnInASavedItemLeavesItAsItWas() throws {
    try withHousehold { household, _ in
      try household.addPacking("Passports", "Towels")
      try household.check("Passports")
      let ids = try household.task("Pack").checklist.map(\.id)
      let form = form(household, try household.task("Pack"))
      let row = form.checklist[0].row
      #expect(form.splitLines("Passports\n", inRow: row))
      #expect(form.checklist.map(\.text) == ["Passports", "", "Towels"])
      #expect(form.checklist.map(form.isChecked) == [true, false, false])
      #expect(form.checklist[1].row == row)
      #expect(!form.hasChanges)
      form.setText(inRow: row, to: "Chargers")
      form.save()
      #expect(try household.packing() == ["Passports *", "Chargers", "Towels"])
      let saved = try household.task("Pack").checklist.map(\.id)
      #expect([saved[0], saved[2]] == ids)
    }
  }

  @Test func pastedLinesEachMakeAnItemUntilTheChecklistIsFull() throws {
    try withHousehold { household, _ in
      let form = form(household)
      let row = try #require(form.addItem())
      #expect(form.splitLines("\nPassports\r\n\n  \nChargers\nTowels", inRow: row))
      #expect(form.checklist.map(\.text) == ["Passports", "Chargers", "Towels"])
      #expect(form.checklist.last?.row == row)
      #expect(form.canAddItem && form.checklistLimit == nil)

      let numbers = (1...120).map(String.init).joined(separator: "\n")
      #expect(form.splitLines(numbers, inRow: row))
      #expect(form.checklist.count == 100 && form.checklist.last?.text == "98")
      #expect(form.checklist.last?.row == row)
      #expect(!form.canAddItem && form.addItem() == nil)
      #expect(form.checklistLimit == "A checklist can have up to 100 items.")
      // Return has nothing to start.
      #expect(!form.splitLines("98\n", inRow: row))
      #expect(form.checklist.last?.text == "98")
      // Nor does it, or a paste, take what follows the cursor.
      #expect(!form.splitLines("9\n", before: "8", inRow: row))
      #expect(form.splitLines("9\n10", before: "8", inRow: row))
      #expect(form.checklist.count == 100 && form.checklist.last?.text == "98")
      form.draft.title = "Pack"
      form.save()
      #expect(try household.task("Pack").checklistLabel == "0 of 100")
    }
  }

  @Test func anItemThatIsTooLongKeepsTheFormFromSaving() throws {
    try withHousehold { household, _ in
      let form = form(household)
      form.draft.title = "Pack"
      let item = try #require(form.addItem())
      form.setText(inRow: item, to: String(repeating: "a", count: 201))
      #expect(!form.canSave)
      #expect(form.checklistLimit == "An item can have up to 200 characters.")
      form.setText(inRow: item, to: String(repeating: "a", count: 200) + " ")
      #expect(form.canSave && form.checklistLimit == nil)
    }
  }

  // A check on a saved item counts at once, though the form closes without saving. One on a new item is
  // saved with it.
  @Test func aCheckInTheFormCountsAtOnce() throws {
    try withHousehold { household, _ in
      try household.addPacking("Passports", "Chargers")
      let model = opened(household)
      try model.open(household.task("Pack"))
      var form = try #require(model.form)
      form.setChecked(form.checklist[0], true)
      #expect(form.isChecked(form.checklist[0]) && !form.hasChanges)
      let new = try #require(form.addItem())
      form.setText(inRow: new, to: "Towels")
      form.setChecked(form.checklist[2], true)
      #expect(form.isChecked(form.checklist[2]) && form.hasChanges)
      #expect(try household.packing() == ["Passports *", "Chargers"])
      model.form = nil
      #expect(try household.packing() == ["Passports *", "Chargers"])

      try model.open(household.task("Pack"))
      form = try #require(model.form)
      #expect(form.checklist.map(form.isChecked) == [true, false])
      form.setText(inRow: try #require(form.addItem()), to: "Towels")
      form.setChecked(form.checklist[2], true)
      form.setChecked(form.checklist[0], false)
      form.save()
      #expect(try household.packing() == ["Passports", "Chargers", "Towels *"])
    }
  }

  // The form shows the checks that the other person makes while it is open, and saving keeps them.
  @Test func theFormFollowsTheOtherPersonsChecks() throws {
    try withHousehold { household, _ in
      try household.addPacking("Passports", "Chargers")
      let model = opened(household)
      try model.open(household.task("Pack"))
      let form = try #require(model.form)
      let (passports, chargers) = (form.checklist[0], form.checklist[1])
      try household.receive([passports.id: [.done: .bool(true)]], removing: chargers.id)
      model.timeChanged()
      #expect(form.isChecked(passports) && !form.hasChanges)
      form.setChecked(chargers, true)
      #expect(form.failure == "That item is no longer there.")
      form.setText(inRow: passports.row, to: "Both passports")
      form.save()
      #expect(try household.packing() == ["Both passports *"])
    }
  }

  @Test func theFormUnchecksTheItemsAsAMissedTurnMakesWay() throws {
    let rule = RepeatRule(every: 1, .schedule(.any, missed: .move), zone: "America/Los_Angeles")
    try withHousehold { household, time in
      try household.addPacking("Passports", "Chargers", repeats: rule)
      let model = opened(household)
      try model.open(household.task("Pack"))
      let form = try #require(model.form)
      form.setChecked(form.checklist[0], true)
      time.advance(by: 24 * hour)
      model.timeChanged()
      #expect(form.checklist.map(form.isChecked) == [false, false])
      form.setChecked(form.checklist[0], true)
      #expect(form.checklist.map(form.isChecked) == [true, false])
      #expect(try household.packing() == ["Passports *", "Chargers"])
    }
  }

  @Test func movesAndRemovesItems() throws {
    try withHousehold { household, _ in
      try household.addPacking("One", "Two", "Three")
      let form = form(household, try household.task("Pack"))
      @MainActor func item(_ text: String) throws -> TaskDraft.Item {
        let item = form.checklist.first { $0.text == text }
        return try #require(item, "No item \(text)")
      }
      #expect(try form.moves(of: item("One")) == [.down, .toBottom])
      #expect(try form.moves(of: item("Two")) == Move.allCases)
      for (move, order) in [
        (Move.down, ["Two", "One", "Three"]), (.toBottom, ["Two", "Three", "One"]),
        (.up, ["Two", "One", "Three"]), (.toTop, ["One", "Two", "Three"]),
      ] {
        try form.move(item("One"), move)
        #expect(form.checklist.map(\.text) == order, "\(move)")
      }
      #expect(!form.hasChanges)
      // Drags report where the item was and which one it goes before. Two end where they began.
      for (from, to, order) in [
        (2, 0, ["Three", "One", "Two"]), (0, 3, ["One", "Two", "Three"]),
        (1, 1, ["One", "Two", "Three"]),
        (1, 2, ["One", "Two", "Three"]), (2, 1, ["One", "Three", "Two"]),
      ] {
        form.moveItem(at: [from], to: to, typingIn: nil)
        #expect(form.checklist.map(\.text) == order, "\(from) to \(to)")
      }
      try form.removeItem(item("One").id)
      #expect(form.hasChanges)
      form.save()
      #expect(try household.packing() == ["Three", "Two"])
    }
  }

  // Each drag leaves SwiftUI no row to move, and leaves the keyboard's where it is.
  @Test func aDragReplacesTheRowsItPassedOrItsOwn() throws {
    try withHousehold { household, _ in
      try household.addPacking("One", "Two", "Three", "Four")
      let form = form(household, try household.task("Pack"))
      // Which rows a drag of the third item to the top leaves, by their text.
      @MainActor func kept(typingIn typed: String?) -> [String] {
        let rows = form.checklist.map(\.row)
        form.moveItem(at: [2], to: 0, typingIn: form.checklist.first { $0.text == typed }?.row)
        #expect(Set(form.checklist.map(\.row)).count == rows.count)
        return form.checklist.filter { rows.contains($0.row) }.map(\.text)
      }
      #expect(kept(typingIn: nil) == ["Three", "Four"])
      #expect(kept(typingIn: "Two") == ["Two", "Four"])
      // This one passes the row being typed in.
      #expect(kept(typingIn: "Two") == ["Two", "Three", "Four"])
      #expect(form.checklist.map(\.text) == ["One", "Two", "Three", "Four"])
      // Those that end where they began replace nothing.
      let rows = form.checklist.map(\.row)
      for (from, to) in [(1, 1), (1, 2), (3, 4), (4, 0)] {
        form.moveItem(at: [from], to: to, typingIn: nil)
      }
      #expect(form.checklist.map(\.row) == rows)
      #expect(!form.hasChanges)
    }
  }

  // Each starts folded, and one phone's unfolding is its own.
  @Test func unfoldsAChecklistAndChecksItsItems() throws {
    try withHousehold { household, _ in
      try household.addPacking("Passports", "Chargers")
      let model = opened(household)
      let task = try household.task("Pack")
      let before = try household.record("Pack")
      #expect(!model.isUnfolded(task))
      model.toggleChecklist(of: task)
      #expect(model.isUnfolded(task))
      #expect(try household.record("Pack") == before)
      model.setChecked(task.checklist[1], of: task, true)
      let shown = try #require(model.list?.open.first)
      #expect(shown.checklistLabel == "1 of 2" && model.isUnfolded(shown))
      model.toggleChecklist(of: shown)
      #expect(!model.isUnfolded(shown))
    }
  }

  private func form(_ household: Household, _ task: TaskItem? = nil) -> TaskFormModel {
    TaskFormModel(
      household: household,
      viewer: Viewer(person: .owner, names: testNames),
      task: task,
      list: .owner
    ) {}
  }

  // Shows the lists as the app does.
  private func opened(_ household: Household) -> ListModel {
    let model = ListModel(household: household, viewer: Viewer(person: .owner, names: testNames))
    model.start()
    return model
  }
}
