import AppSync
import Foundation

// What was checked off in the past turns of a repeating task with a checklist, each with the items as they
// read then. The whole goes with each edit that adds to it. So each text, and each list of them, is here
// once, and a turn of 20 items takes under 30 bytes.
public struct ItemHistory: Hashable, Sendable {
  // Which turn, by which the same one from two phones is told to be one.
  public enum Key: Hashable, Sendable {
    // One that was done, at this time, as `History` has it.
    case done(Int)
    // One that made way for the next with something checked off, by the day of its date.
    case missed(Day)
  }

  public struct Item: Hashable, Sendable {
    public let text: String
    public let isChecked: Bool

    public init(text: String, isChecked: Bool) {
      self.text = text
      self.isChecked = isChecked
    }
  }

  fileprivate struct Entry: Hashable {
    let key: Key
    // Which of the lists it had.
    let list: Int
    // Which of that list's items were checked off, four to each hexadecimal digit, the first of them in
    // the digit's lowest bit.
    let checked: String
  }

  private var texts: [String] = []
  // The items that a turn had, in order, by where their texts are.
  private var lists: [[Int]] = []
  private var entries: [Entry] = []

  public init() {}

  public var keys: [Key] { entries.map(\.key) }

  // The items that each turn had, in the order the turns were added.
  public var turns: [(key: Key, items: [Item])] { entries.map { ($0.key, items(of: $0)) } }

  // How many items were checked off, in all the turns together.
  public var countChecked: Int {
    entries.reduce(0) { count, entry in
      entry.checked.compactMap(\.hexDigitValue).reduce(count) { $0 + $1.nonzeroBitCount }
    }
  }

  // Adds a turn that isn't here yet.
  public mutating func add(_ key: Key, _ items: [Item]) {
    let list = items.map { Self.place(of: $0.text, in: &texts) }
    let checked = Self.digits(items.map(\.isChecked))
    entries.append(Entry(key: key, list: Self.place(of: list, in: &lists), checked: checked))
  }

  // Checks off the items with these texts in a missed turn that is here already. Two of its items can
  // have the same text, and one that is checked off already is taken to be the one meant.
  public mutating func check(_ texts: [String], onMissed day: Day) {
    guard let index = entries.firstIndex(where: { $0.key == .missed(day) }) else { return }
    let items = items(of: entries[index])
    var rest = texts
    func take(_ item: Item) -> Bool {
      guard let place = rest.firstIndex(of: item.text) else { return false }
      rest.remove(at: place)
      return true
    }
    for item in items where item.isChecked { _ = take(item) }
    let checked = Self.digits(items.map { $0.isChecked || take($0) })
    entries[index] = Entry(key: .missed(day), list: entries[index].list, checked: checked)
  }

  // Takes out the turn that was done at a time.
  public mutating func removeDone(at time: Int) {
    if let index = entries.lastIndex(where: { $0.key == .done(time) }) { entries.remove(at: index) }
  }

  private func items(of entry: Entry) -> [Item] {
    let digits = entry.checked.compactMap(\.hexDigitValue)
    return lists[entry.list].enumerated()
      .map { place, text in
        Item(text: texts[text], isChecked: digits[place / 4] >> (place % 4) & 1 == 1)
      }
  }

  // An entry's digits for whether each of its items was checked off.
  private static func digits(_ checked: [Bool]) -> String {
    stride(from: 0, to: checked.count, by: 4)
      .map { start in
        let digit = checked[start...].prefix(4).enumerated()
          .reduce(0) { $0 | ($1.element ? 1 << $1.offset : 0) }
        return String(digit, radix: 16)
      }
      .joined()
  }

  private static func place<Element: Equatable>(
    of element: Element,
    in elements: inout [Element]
  ) -> Int {
    if let index = elements.firstIndex(of: element) { return index }
    elements.append(element)
    return elements.count - 1
  }
}

// How a task's record holds it.
extension ItemHistory {
  // Nil for what isn't one, or is one from a newer build that this one can't read.
  public init?(_ value: FieldValue) {
    guard case .object(let members) = value, members.count == 3,
      case .array(let texts)? = members["texts"], case .array(let lists)? = members["lists"],
      case .array(let turns)? = members["turns"]
    else { return nil }
    for text in texts {
      guard case .string(let text) = text else { return nil }
      self.texts.append(text)
    }
    for list in lists {
      guard case .array(let items) = list else { return nil }
      var places: [Int] = []
      for item in items {
        guard case .integer(let place) = item, self.texts.indices.contains(place) else {
          return nil
        }
        places.append(place)
      }
      self.lists.append(places)
    }
    for turn in turns {
      guard let entry = Entry(turn), self.lists.indices.contains(entry.list),
        entry.checked.count == (self.lists[entry.list].count + 3) / 4
      else { return nil }
      entries.append(entry)
    }
  }

  public var value: FieldValue {
    .object([
      "texts": .array(texts.map(JSONValue.string)),
      "lists": .array(lists.map { .array($0.map(JSONValue.integer)) }),
      "turns": .array(entries.map(\.json)),
    ])
  }
}

extension ItemHistory.Entry {
  fileprivate init?(_ json: JSONValue) {
    guard case .array(let parts) = json, parts.count == 3, case .integer(let list) = parts[1],
      case .string(let checked) = parts[2], checked.allSatisfy(\.isHexDigit)
    else { return nil }
    switch parts[0] {
    case .integer(let time): key = .done(time)
    case .string(let text):
      guard let day = Day(text) else { return nil }
      key = .missed(day)
    default: return nil
    }
    (self.list, self.checked) = (list, checked)
  }

  fileprivate var json: JSONValue {
    let turn: JSONValue =
      switch key {
      case .done(let time): .integer(time)
      case .missed(let day): .string(day.text)
      }
    return .array([turn, .integer(list), .string(checked)])
  }
}

extension SyncRecord {
  // Nil when a newer build wrote it in a way that this one can't read, and so has to leave alone.
  public var itemHistory: ItemHistory? {
    guard let field = fields[.itemHistory] else { return ItemHistory() }
    return ItemHistory(field.value)
  }
}
