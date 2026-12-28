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

  // Both phones can work out one that nobody finished.
  @Test func keepsOneOfAMissedTurn() throws {
    let day = try #require(Day("2026-12-25"))
    var history = ItemHistory()
    history.add(.missed(day), Self.items(["Floss", "Read"], [0, 1]))
    history.add(.missed(day), Self.items(["Floss", "Read"], [1]))
    #expect(history.turns.map(\.items) == [Self.items(["Floss", "Read"], [0, 1])])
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
}
