import AppSync
import Foundation
import HoneydoSync
import Testing

struct ItemHistoryTests {
  // Of items with these texts, the ones that `checked` has the places of checked off.
  private static func items(_ texts: [String], _ checked: Set<Int>) -> [ItemHistory.Item] {
    texts.enumerated()
      .map { ItemHistory.Item(text: $0.element, isChecked: checked.contains($0.offset)) }
  }

  // Nine take three digits, and two can have one text.
  @Test func readsAsItWasWritten() throws {
    let day = try #require(Day("2026-12-25"))
    let texts = ["Vitamins", "Stretch", "Floss", "Floss", "Read", "Walk", "Rest", "Tea", "Bed"]
    let turns: [(ItemHistory.Key, [ItemHistory.Item])] = [
      (.done(time(1)), Self.items(texts, [0, 3, 8])),
      (.missed(day), Self.items(["Stretch", "Walk"], [1])),
      (.done(time(2)), Self.items(texts, Set(texts.indices))),
      (.done(time(3)), Self.items(["Stretch", "Walk"], [])),
    ]
    var history = ItemHistory()
    for (key, items) in turns { history.add(key, items) }
    for history in [history, try #require(ItemHistory(history.value))] {
      #expect(history.keys == turns.map(\.0))
      #expect(history.turns.map(\.items) == turns.map(\.1))
    }
    #expect(ItemHistory(ItemHistory().value) == ItemHistory())
  }

  // Each text checks off one item, and only the missed turn of that day changes.
  @Test(
    arguments: [
      (["Read"], [1, 4]), (["Floss"], [1]), (["Floss", "Floss"], [1, 2]),
      (["Walk", "Read", "Tea"], [1, 3, 4]), ([], [1]),
    ] as [([String], Set<Int>)]
  )
  func checksOffMoreOfAMissedTurn(texts: [String], checked: Set<Int>) throws {
    let (day, next) = (try #require(Day("2026-12-25")), try #require(Day("2026-12-26")))
    let items = ["Rest", "Floss", "Floss", "Walk", "Read"]
    var history = ItemHistory()
    history.add(.done(time(1)), Self.items(items, [0]))
    history.add(.missed(day), Self.items(items, [1]))
    let found = Self.items(texts, Set(texts.indices)) + [.init(text: "Rest", isChecked: false)]
    history.check(found, onMissed: day)
    history.check(found, onMissed: next)
    #expect(history.keys == [.done(time(1)), .missed(day)])
    #expect(history.turns.map(\.items) == [Self.items(items, [0]), Self.items(items, checked)])
    #expect(history.countChecked == 1 + checked.count)
  }

  // A project's tasks, of which some have items beneath them.
  private static func tasks(_ checked: Set<Int>) -> [ItemHistory.Item] {
    let lists = [("Measure", ["Beds", "Paths"]), ("Order seeds", []), ("Dig", ["Beds"])]
    var place = -1
    func isNextChecked() -> Bool {
      place += 1
      return checked.contains(place)
    }
    return lists.map { title, items in
      let isChecked = isNextChecked()
      return .init(
        text: title,
        isChecked: isChecked,
        items: items.map { .init(text: $0, isChecked: isNextChecked()) }
      )
    }
  }

  @Test func keepsTheItemsBeneathAProjectsTasks() throws {
    let day = try #require(Day("2026-12-25"))
    var history = ItemHistory()
    history.add(.done(time(1)), Self.tasks([0, 2, 5]))
    history.add(.missed(day), Self.tasks([5]))
    history.add(.done(time(2)), Self.items(["Measure", "Dig"], [1]))
    // Each goes to its own task's item, and one that the turn had no task for goes nowhere.
    let found: [ItemHistory.Item] = [
      .init(text: "Order seeds", isChecked: true),
      .init(text: "Dig", isChecked: true, items: [.init(text: "Beds", isChecked: false)]),
      .init(text: "Measure", isChecked: false, items: [.init(text: "Paths", isChecked: true)]),
      .init(text: "Water", isChecked: true, items: [.init(text: "Beds", isChecked: true)]),
    ]
    history.check(found, onMissed: day)
    let turns = [
      Self.tasks([0, 2, 5]), Self.tasks([2, 3, 4, 5]), Self.items(["Measure", "Dig"], [1]),
    ]
    for history in [history, try #require(ItemHistory(history.value))] {
      #expect(history.turns.map(\.items) == turns)
      #expect(history.countChecked == 8)
    }
  }

  // Which task each was reads back, and stays apart from its text. A build from before those reads one without them.
  @Test func saysWhichTaskEachWas() throws {
    let (mop, dust) = (UUID(), UUID())
    let turns: [[ItemHistory.Item]] = [
      [
        .init(
          text: "Mop",
          isChecked: true,
          items: [.init(text: "Bucket", isChecked: false)],
          task: mop
        ),
        .init(text: "Dust", isChecked: false, task: dust),
      ],
      [.init(text: "Mop the hall", isChecked: false, task: mop)],
      [.init(text: "Mop", isChecked: false)],
    ]
    var history = ItemHistory()
    for (minute, items) in turns.enumerated() { history.add(.done(time(minute)), items) }
    for history in [history, try #require(ItemHistory(history.value))] {
      #expect(history.turns.map(\.items) == turns)
      #expect(history.contains(mop) && !history.contains(UUID()))
    }
    var plain = ItemHistory()
    plain.add(.done(time(0)), Self.tasks([0]))
    guard case .object(let members) = plain.value else {
      Issue.record("Not an object")
      return
    }
    #expect(members.keys.sorted() == ["lists", "texts", "turns"])
  }

  // What nothing said the task of goes by its text. A turn with nothing else to tell goes too, and so do the words
  // of what is gone.
  @Test func leavesNothingOfATask() throws {
    let (mop, dust) = (UUID(), UUID())
    let days = try ["2026-12-25", "2026-12-26"].map { try #require(Day($0)) }
    func item(_ text: String, _ isChecked: Bool, _ task: UUID? = nil) -> ItemHistory.Item {
      let items = text == "Mop" ? [ItemHistory.Item(text: "Bucket", isChecked: true)] : []
      return .init(text: text, isChecked: isChecked, items: items, task: task)
    }
    var history = ItemHistory()
    history.add(.done(time(1)), [item("Mop", true), item("Dust", true)])
    history.add(.done(time(2)), [item("Mop", true)])
    history.add(.missed(days[0]), [item("Mop", true), item("Dust", false)])
    history.add(.missed(days[1]), [item("Mop", false), item("Dust", true)])
    history.add(.done(time(3)), [item("Wipe", false, mop), item("Mop", false, dust)])
    history.identify(["Mop": mop, "Dust": dust, "Sweep": UUID()])
    let whole = history
    history.remove([UUID()])
    #expect(history == whole)

    history.remove([mop])
    #expect(history.keys == [.done(time(1)), .missed(days[1]), .done(time(3))])
    #expect(
      history.turns.map(\.items) == [
        [item("Dust", true, dust)], [item("Dust", true, dust)], [item("Mop", false, dust)],
      ]
    )
    #expect(!"\(history.value)".contains("Wipe") && !history.contains(mop))
  }

  // Two of a missed turn's tasks can have the same text, and what is checked off later goes to its own.
  @Test func checksOffTheTaskThatIsMeant() throws {
    let day = try #require(Day("2026-12-25"))
    let (hall, stairs) = (UUID(), UUID())
    func items(_ checked: UUID?) -> [ItemHistory.Item] {
      [hall, stairs].map { .init(text: "Sweep", isChecked: $0 == checked, task: $0) }
    }
    var history = ItemHistory()
    history.add(.missed(day), items(nil))
    history.check([.init(text: "Sweep", isChecked: true, task: stairs)], onMissed: day)
    #expect(history.turns.map(\.items) == [items(stairs)])
  }

  @Test func takesOutATurnThatWasDone() throws {
    let day = try #require(Day("2026-12-25"))
    var history = ItemHistory()
    history.add(.done(time(1)), Self.items(["Floss"], [0]))
    history.add(.missed(day), Self.items(["Floss"], [0]))
    history.add(.done(time(2)), Self.items(["Read"], [0]))
    history.removeDone(at: time(2))
    history.removeDone(at: time(3))
    #expect(history.keys == [.done(time(1)), .missed(day)])
  }

  // The whole field goes with each one. The routine changes every month, and a different few of its items
  // are left out each day.
  @Test func tenYearsOfADailyRoutineFitInAPush() throws {
    var history = ItemHistory()
    var texts = (0..<20).map { "Something to do every morning \($0)" }
    var random = SystemRandomNumberGenerator()
    for day in 0..<3_653 {
      if day % 30 == 29 { texts[day % 20] = "Something new to do from day \(day)" }
      let checked = Set((0..<20).filter { _ in Int.random(in: 0..<5, using: &random) > 0 })
      history.add(.done(time(day * 1_440)), Self.items(texts, checked))
    }
    let size = try JSONEncoder().encode(JSONValue(history.value)).count
    #expect(size < SyncLimits.pushBytes / 8)
  }

  // As do those of a daily project as large as one gets. A turn takes as much room in any year.
  @Test func tenYearsOfADailyProjectFitInAPush() throws {
    var history = ItemHistory()
    let texts = (0..<SyncLimits.projectTasks).map { "Something to do every morning \($0)" }
    for day in 0..<100 {
      history.add(.done(time(day * 1_440)), Self.items(texts, [day % texts.count]))
    }
    let size = try JSONEncoder().encode(JSONValue(history.value)).count
    #expect(size / 100 * 3_653 < SyncLimits.pushBytes)
  }
}
