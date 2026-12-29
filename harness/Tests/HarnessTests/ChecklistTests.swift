import AppSync
import AppSyncHarness
import AppSyncPhone
import AppSyncServer
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

extension TestPhone {
  // The items of a task, the checked ones marked.
  fileprivate func items(_ title: String) throws -> [String] {
    try task(title).checklist.map { $0.isChecked ? "\($0.text) *" : $0.text }
  }

  // Each entry of a task's history, from the latest: the seconds after the phones' start that it was done
  // at, or "missed" for a turn that nobody finished, then its items, the checked ones marked.
  fileprivate func history(_ title: String) throws -> [String] {
    try task(title).history(in: household.calendar)
      .map { entry in
        let time = "\(Int(entry.date.timeIntervalSince(PhoneTime.start)))"
        let items = entry.items.map { $0.isChecked ? "\($0.text) *" : $0.text }
        return ([entry.isFinished ? time : "missed"] + items).joined(separator: ", ")
      }
  }

  fileprivate func check(_ text: String, of title: String, _ checked: Bool = true) throws {
    let task = try task(title)
    let item = try #require(task.checklist.first { $0.text == text }, "No item \(text)")
    try household.setChecked(item.id, of: task.id, checked)
  }
}

extension TaskDraft {
  fileprivate mutating func add(_ texts: String...) {
    checklist += texts.map { Item(text: $0) }
  }

  fileprivate mutating func reword(_ text: String, to other: String) {
    for index in checklist.indices where checklist[index].text == text {
      checklist[index].text = other
    }
  }

  fileprivate mutating func remove(_ text: String) { checklist.removeAll { $0.text == text } }
}

// What becomes of a checklist as phones change it apart.
@Suite(.timeLimit(.minutes(5)))
struct ChecklistTests {
  struct Race: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let actions: [RaceTests.Action]
    let items: [String]
  }

  private static let races: [Race] = [
    Race(
      testDescription: "Two items checked off, one by each person",
      actions: [
        .ann(at: 10) { ann, _ in try ann.check("Passports", of: "Pack") },
        .ben(at: 20) { ben, _ in try ben.check("Chargers", of: "Pack") },
      ],
      items: ["Passports *", "Chargers *", "Towels"]
    ),
    Race(
      testDescription: "One item checked off by one person and unchecked again by the other",
      actions: [
        .ann(at: 10) { ann, _ in try ann.check("Passports", of: "Pack") },
        .ben(at: 20) { ben, _ in
          try ben.check("Passports", of: "Pack")
          try ben.check("Passports", of: "Pack", false)
        },
      ],
      items: ["Passports", "Chargers", "Towels"]
    ),
    Race(
      testDescription: "Checked off before the other person rewords it",
      actions: [
        .ben(at: 10) { ben, _ in try ben.check("Chargers", of: "Pack") },
        .ann(at: 20) { ann, _ in
          try ann.edit("Pack") { $0.reword("Chargers", to: "Both chargers") }
        },
      ],
      items: ["Passports", "Both chargers *", "Towels"]
    ),
    Race(
      testDescription: "Checked off after the other person rewords and moves it",
      actions: [
        .ann(at: 10) { ann, _ in
          try ann.edit("Pack") { draft in
            draft.reword("Chargers", to: "Both chargers")
            draft.checklist.swapAt(0, 1)
          }
        },
        .ben(at: 20) { ben, _ in try ben.check("Chargers", of: "Pack") },
      ],
      items: ["Both chargers *", "Passports", "Towels"]
    ),
    Race(
      testDescription: "Checked off before the other person removes it",
      actions: [
        .ben(at: 10) { ben, _ in try ben.check("Chargers", of: "Pack") },
        .ann(at: 20) { ann, _ in try ann.edit("Pack") { $0.remove("Chargers") } },
      ],
      items: ["Passports", "Towels"]
    ),
    Race(
      testDescription: "Checked off after the other person removes it",
      actions: [
        .ann(at: 10) { ann, _ in try ann.edit("Pack") { $0.remove("Chargers") } },
        .ben(at: 20) { ben, _ in try ben.check("Chargers", of: "Pack") },
      ],
      items: ["Passports", "Towels"]
    ),
    Race(
      testDescription: "Items added on three phones, which settle in turn",
      actions: [
        .ann(at: 20) { ann, _ in try ann.edit("Pack") { $0.add("Snacks", "Hats") } },
        .ben(at: 10) { ben, _ in try ben.edit("Pack") { $0.add("Sunscreen") } },
        .bensOther(at: 30) { other, _ in try other.edit("Pack") { $0.add("Books") } },
      ],
      items: ["Passports", "Chargers", "Towels", "Sunscreen", "Snacks", "Hats", "Books"]
    ),
    Race(
      testDescription: "Checked off while the other person assigns the task back",
      actions: [
        .ben(at: 10) { ben, _ in try ben.edit("Pack") { $0.list = .owner } },
        .ann(at: 20) { ann, _ in try ann.check("Towels", of: "Pack") },
      ],
      items: ["Passports", "Chargers", "Towels *"]
    ),
  ]

  // The phones act before any of them syncs again, then sync in either order.
  @Test(arguments: races, [false, true])
  func allPhonesAgreeOnTheItems(race: Race, isBenFirst: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try ann.add("Pack", to: .second) { $0.add("Passports", "Chargers", "Towels") }
      let pack = try ann.task("Pack").id
      #expect(try await server.settle(ann, ben, other) == [])
      try act(race.actions, on: pack, ann, ben, other)
      let order = isBenFirst ? [other, ben, ann] : [ann, ben, other]
      #expect(try await server.settle(order[0], order[1], order[2]) == [])
      for phone in order { #expect(try phone.items("Pack") == race.items) }
    }
  }

  private static let first = minute(60)
  private static let second = minute(60 + 24 * 60)
  private static func daily(_ missed: RepeatRule.Missed) -> RepeatRule {
    RepeatRule(every: 1, .schedule(.any, missed: missed), zone: "America/Los_Angeles")
  }

  // Those made before Ben checked the task off were for the turn he did, though his phone hadn't heard of
  // them. One made after is for the next.
  @Test(arguments: [false, true])
  func checkingOffARepeatingTaskClearsTheOtherPersonsChecks(isBenFirst: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try Self.addRepeating(by: ann)
      #expect(try await server.settle(ann, ben, other) == [])
      ann.time.set(10)
      try ann.check("Passports", of: "Pack")
      ben.time.set(20)
      try ben.check("Chargers", of: "Pack")
      try ben.complete("Pack")
      ann.time.set(30)
      try ann.check("Towels", of: "Pack")
      let order = isBenFirst ? [ben, ann, other] : [ann, ben, other]
      #expect(try await server.settle(order[0], order[1], order[2]) == [])
      for phone in order {
        #expect(try phone.task("Pack").due == Due(at: Self.second))
        #expect(try phone.items("Pack") == ["Passports", "Chargers", "Towels *"])
      }

      other.time.set(40)
      try other.household.setCompleted(other.task("Pack").id, false)
      #expect(try await server.settle(other, ann, ben) == [])
      for phone in order {
        #expect(try phone.task("Pack").due == Due(at: Self.first))
        #expect(try phone.items("Pack") == ["Passports", "Chargers *", "Towels"])
      }
    }
  }

  // Ann edits the turn that took over at midnight, before her phone hears of what Ben checked off on
  // either day. Only what each of them checked since then stays.
  @Test(arguments: ["date", "repeat", "list"], [false, true])
  func theTurnAfterAMissedOneKeepsOnlyItsChecks(change: String, isBenFirst: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try Self.addRepeating(by: ann, missed: .move)
      try ann.edit("Pack") { $0.add("Hats") }
      ann.time.set(10)
      try ann.check("Passports", of: "Pack")
      #expect(try await server.settle(ann, ben, other) == [])
      ben.time.set(20)
      try ben.check("Towels", of: "Pack")
      #expect(try ben.items("Pack") == ["Passports *", "Chargers", "Towels *", "Hats"])

      for phone in [ann, ben, other] { phone.time.set(Self.dayLater) }
      let none = ["Passports", "Chargers", "Towels", "Hats"]
      for phone in [ann, ben, other] { #expect(try phone.items("Pack") == none) }
      try ben.check("Chargers", of: "Pack")
      ann.time.set(Self.dayLater + 10)
      try ann.check("Hats", of: "Pack")
      try ann.edit("Pack") { draft in
        switch change {
        case "date": draft.due = Due(at: Self.second + 24 * 3600)
        case "repeat": draft.repeats?.every = 2
        default: draft.list = .owner
        }
      }
      #expect(try ann.items("Pack") == ["Passports", "Chargers", "Towels", "Hats *"])
      let order = isBenFirst ? [ben, ann, other] : [ann, ben, other]
      #expect(try await server.settle(order[0], order[1], order[2]) == [])
      for phone in order {
        #expect(try phone.items("Pack") == ["Passports", "Chargers *", "Towels", "Hats *"])
        #expect(try phone.task("Pack").timesDone.isEmpty)
      }
    }
  }

  private static let dayLater = 24 * 3600

  // Each checked something off the day before that the other's phone knows, and then touches the new turn
  // before the phones sync again.
  @Test(arguments: [false, true])
  func bothPhonesKeepOneOfATurnThatNobodyFinished(isBenFirst: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try Self.addRepeating(by: ann, missed: .move)
      ann.time.set(10)
      try ann.check("Passports", of: "Pack")
      #expect(try await server.settle(ann, ben, other) == [])
      ben.time.set(20)
      try ben.check("Towels", of: "Pack")
      #expect(try await server.settle(ben, ann, other) == [])

      let missed = "missed, Passports *, Chargers, Towels *"
      for phone in [ann, ben, other] {
        phone.time.set(Self.dayLater)
        #expect(try phone.history("Pack") == [missed])
      }
      try ann.check("Passports", of: "Pack")
      ben.time.set(Self.dayLater + 10)
      try ben.edit("Pack") { $0.reword("Towels", to: "Beach towels") }
      for phone in [ann, ben] { #expect(try phone.history("Pack") == [missed]) }
      let order = isBenFirst ? [ben, ann, other] : [ann, ben, other]
      #expect(try await server.settle(order[0], order[1], order[2]) == [])
      for phone in order {
        #expect(try phone.history("Pack") == [missed])
        #expect(try phone.items("Pack") == ["Passports *", "Chargers", "Beach towels"])
        #expect(try phone.task("Pack").timesDone.isEmpty)
      }
    }
  }

  // Ann's phone writes the missed turn before it hears of what Ben checked off for it. His check still
  // counts, whether or not his phone wrote the turn too, and whichever phone's ID is the greater.
  @Test(arguments: ["check", "add", "reword"], [false, true])
  func aCheckThatComesLateCountsForTheMissedTurn(change: String, bothWrite: Bool) async throws {
    for isBenFirst in [false, true] {
      try await withPhones { server, ann, ben, other in
        let (early, late) = isBenFirst ? (ben, ann) : (ann, ben)
        try Self.addRepeating(by: ann, missed: .move)
        #expect(try await server.settle(ann, ben, other) == [])
        early.time.set(10)
        try early.check("Passports", of: "Pack")
        #expect(try await server.settle(ann, ben, other) == [])
        late.time.set(20)
        try late.check("Towels", of: "Pack")

        for phone in [ann, ben, other] { phone.time.set(Self.dayLater) }
        switch change {
        case "check": try early.check("Chargers", of: "Pack")
        case "add": try early.edit("Pack") { $0.add("Hats") }
        default: try early.edit("Pack") { $0.reword("Chargers", to: "Cables") }
        }
        let missed = "missed, Passports *, Chargers, Towels"
        #expect(try early.history("Pack") == [missed] && late.history("Pack") == ["\(missed) *"])
        late.time.set(Self.dayLater + 10)
        if bothWrite { try late.check("Towels", of: "Pack") }
        #expect(try await server.settle(early, late, other) == [])
        for phone in [ann, ben, other] {
          #expect(try phone.history("Pack") == ["\(missed) *"])
        }
      }
    }
  }

  // Ann's phone writes the first missed turn, and Ben's, a day later, both that and the next. Whichever
  // phone's ID is the greater, his stays, along with what she checked off for the next.
  @Test func thePhoneThatKnowsOfMoreMissedTurnsKeepsThemAll() async throws {
    for isBenFirst in [false, true] {
      try await withPhones { server, ann, ben, other in
        let (early, late) = isBenFirst ? (ben, ann) : (ann, ben)
        try Self.addRepeating(by: ann, missed: .move)
        #expect(try await server.settle(ann, ben, other) == [])
        ann.time.set(10)
        try ann.check("Passports", of: "Pack")
        #expect(try await server.settle(ann, ben, other) == [])
        early.time.set(Self.dayLater)
        try early.check("Towels", of: "Pack")
        late.time.set(Self.dayLater + 10)
        try late.check("Chargers", of: "Pack")
        late.time.set(2 * Self.dayLater)
        try late.check("Chargers", of: "Pack")
        early.time.set(2 * Self.dayLater)
        #expect(try await server.settle(early, late, other) == [])
        for phone in [ann, ben, other] {
          phone.time.set(2 * Self.dayLater + 10)
          #expect(
            try phone.history("Pack") == [
              "missed, Passports, Chargers *, Towels *", "missed, Passports *, Chargers, Towels",
            ]
          )
        }
      }
    }
  }

  // The later one stands, as in the times done, whichever phone syncs first.
  @Test(arguments: [false, true])
  func aTurnCheckedOffOnBothPhonesHasOneEntry(isBenFirst: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try Self.addRepeating(by: ann)
      #expect(try await server.settle(ann, ben, other) == [])
      ben.time.set(10)
      try ben.check("Chargers", of: "Pack")
      try ben.complete("Pack")
      ann.time.set(20)
      try ann.check("Passports", of: "Pack")
      try ann.complete("Pack")
      let order = isBenFirst ? [ben, ann, other] : [ann, ben, other]
      #expect(try await server.settle(order[0], order[1], order[2]) == [])
      for phone in order {
        #expect(try phone.history("Pack") == ["20, Passports *, Chargers, Towels"])
      }

      other.time.set(30)
      try other.household.setCompleted(other.task("Pack").id, false)
      #expect(try await server.settle(other, ann, ben) == [])
      for phone in order { #expect(try phone.history("Pack").isEmpty) }
    }
  }

  // Ben checks the new turn off, and then Ann, who hasn't heard, checks something off for it. What her phone
  // writes of the turn before never takes the place of what his wrote.
  @Test(arguments: [false, true])
  func aCheckOffKeepsItsItemsWhenTheOtherPersonHasNotHeard(isBenFirst: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try Self.addRepeating(by: ann, missed: .move)
      ann.time.set(10)
      try ann.check("Passports", of: "Pack")
      #expect(try await server.settle(ann, ben, other) == [])
      ben.time.set(Self.dayLater)
      try ben.check("Chargers", of: "Pack")
      try ben.complete("Pack")
      ann.time.set(Self.dayLater + 10)
      try ann.check("Towels", of: "Pack")
      let order = isBenFirst ? [ben, ann, other] : [ann, ben, other]
      #expect(try await server.settle(order[0], order[1], order[2]) == [])
      for phone in order {
        phone.time.set(Self.dayLater + 20)
        #expect(
          try phone.history("Pack") == [
            "\(Self.dayLater), Passports, Chargers *, Towels",
            "missed, Passports *, Chargers, Towels",
          ]
        )
      }
    }
  }

  // Ben's phone has the build before this history, whose check-off leaves the earlier entries, and adds a
  // time without items.
  @Test func anOlderBuildsCheckOffLeavesTheEarlierEntries() async throws {
    try await withPhones { server, ann, ben, other in
      ben.link.hide([.task: [.itemHistory]])
      func settle() async throws {
        for phone in [ben, ann, other, ben] { #expect(await phone.sync() == .synced) }
        #expect(try await server.settle(ann, other) == [])
      }
      try Self.addRepeating(by: ann)
      ann.time.set(10)
      try ann.check("Passports", of: "Pack")
      try ann.complete("Pack")
      try await settle()
      let first = "10, Passports *, Chargers, Towels"
      #expect(try ben.history("Pack") == ["10"])

      ben.time.set(20)
      try ben.check("Towels", of: "Pack")
      let pack = try ben.task("Pack").id
      try ben.complete("Pack")
      try await settle()
      for phone in [ann, other] { #expect(try phone.history("Pack") == ["20", first]) }

      other.time.set(30)
      for entries in [[first], []] {
        try other.household.setCompleted(pack, false)
        try await settle()
        for phone in [ann, other] { #expect(try phone.history("Pack") == entries) }
      }
    }
  }

  // Ben's phone has the build before checklists, which syncs with a server that has them. The update's
  // migration has the phone reconcile, which brings the checklists of tasks it held.
  @Test func anOlderBuildSyncsAndGetsTheChecklistOnceUpdated() async throws {
    try await withPhones { server, ann, ben, _ in
      ben.link.hide([.task: [.checklist]])
      try ann.add("Pack", to: .second) { $0.add("Passports", "Chargers") }
      for phone in [ann, ben] { #expect(await phone.sync() == .synced) }
      #expect(try ben.open(.second) == ["Pack"] && ben.items("Pack").isEmpty)
      ben.time.set(10)
      try ben.edit("Pack") { $0.note = "For the beach" }
      ann.time.set(20)
      try ann.check("Passports", of: "Pack")
      for phone in [ben, ann, ben] { #expect(await phone.sync() == .synced) }
      #expect(try ann.task("Pack").note == "For the beach")

      ben.link.hide([:])
      try ben.store.edit { edit in try SyncTables.reconcile(in: edit.db) }
      #expect(try await server.settle(ben, ann) == [])
      for phone in [ann, ben] {
        #expect(try phone.items("Pack") == ["Passports *", "Chargers"])
        #expect(try phone.task("Pack").note == "For the beach")
      }
    }
  }

  // The same build checks off a repeating task. It leaves the items checked for the next turn, and drops
  // the checks kept for the turns before, but nothing else.
  @Test func anOlderBuildsCheckOffLeavesTheChecks() async throws {
    try await withPhones { server, ann, ben, other in
      ben.link.hide([.task: [.checklist]])
      // His phone can't match its feed, which holds a field it doesn't know.
      func settle() async throws {
        for phone in [ben, ann, other, ben] { #expect(await phone.sync() == .synced) }
        #expect(try await server.settle(ann, other) == [])
      }
      func expect(_ items: [String], due: Date) throws {
        for phone in [ann, ben, other] { #expect(try phone.task("Pack").due == Due(at: due)) }
        for phone in [ann, other] { #expect(try phone.items("Pack") == items) }
      }
      try Self.addRepeating(by: ann)
      try await settle()
      ann.time.set(10)
      try ann.check("Passports", of: "Pack")
      try ann.complete("Pack")
      try ann.check("Chargers", of: "Pack")
      try await settle()
      try expect(["Passports", "Chargers *", "Towels"], due: Self.second)

      ben.time.set(20)
      try Self.completeOnAnOlderBuild("Pack", on: ben)
      try await settle()
      try expect(["Passports", "Chargers *", "Towels"], due: Self.second + 24 * 3600)

      other.time.set(30)
      for due in [Self.second, Self.first] {
        try other.household.setCompleted(other.task("Pack").id, false)
        try await settle()
        try expect(["Passports", "Chargers *", "Towels"], due: due)
      }
    }
  }

  private static func addRepeating(
    by ann: TestPhone,
    missed: RepeatRule.Missed = .every
  ) throws {
    try ann.add("Pack", to: .second, due: Due(at: first)) { draft in
      draft.repeats = daily(missed)
      draft.add("Passports", "Chargers", "Towels")
    }
  }

  // Checks off a repeating task and rewrites its history without the checks in it, which that build reads
  // past and so never writes back.
  private static func completeOnAnOlderBuild(_ title: String, on phone: TestPhone) throws {
    try phone.complete(title)
    let id = try phone.task(title).id
    let record = try #require(try phone.record(.task, id))
    guard case .object(var history) = record.value(.history),
      case .array(let undos)? = history["undo"]
    else {
      Issue.record("\(title) has no history")
      return
    }
    let older = undos.map { undo -> JSONValue in
      guard case .object(var members) = undo else { return undo }
      members["checked"] = nil
      return .object(members)
    }
    #expect(older != undos)
    history["undo"] = .array(older)
    try phone.write(
      id,
      [.history: .object(history), .completedBy: record.value(.completedBy)]
    )
  }

  private func act(
    _ actions: [RaceTests.Action],
    on task: UUID,
    _ ann: TestPhone,
    _ ben: TestPhone,
    _ other: TestPhone
  ) throws {
    for action in actions {
      let phone =
        switch action.phone {
        case .ann: ann
        case .ben: ben
        case .bensOther: other
        }
      phone.time.set(action.time)
      try action.act(phone, task)
    }
  }
}
