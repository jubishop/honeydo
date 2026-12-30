import AppSync
import Foundation

// What was checked off in the past turns of a repeating task with a checklist, each with the items as they
// read then, or of a repeating project, with its tasks and the items beneath them. The whole goes with each
// edit that adds to it. So each text, each list of them, and each task's ID is here once, and a turn of 20 items
// takes under 30 bytes.
public struct ItemHistory: Hashable, Sendable {
  // Which turn, by which the same one from two phones is told to be one.
  public enum Key: Hashable, Sendable {
    // One that was done, at this time, as `History` has it.
    case done(Int)
    // One that made way for the next with something checked off, by the day of its date.
    case missed(Day)
  }

  // An item of a checklist, or a project's task.
  public struct Item: Hashable, Sendable {
    public let text: String
    public let isChecked: Bool
    // Those of a project's task. An item of a checklist has none.
    public let items: [Item]
    // Which of a project's tasks it is, or nil for an item of a checklist and for one from a build that kept no
    // IDs.
    public let task: UUID?

    public init(text: String, isChecked: Bool, items: [Item] = [], task: UUID? = nil) {
      self.text = text
      self.isChecked = isChecked
      self.items = items
      self.task = task
    }

    // Whether it or an item beneath it was checked off.
    public var hasChecks: Bool { isChecked || items.contains(where: \.isChecked) }

    // Whether nothing says that it is another than this one.
    fileprivate func canBe(_ other: Item) -> Bool {
      text == other.text && (task == other.task || task == nil || other.task == nil)
    }
  }

  // An item of a list, and those beneath it, by where their texts are, and its task by where that is.
  fileprivate struct Place: Hashable {
    let text: Int
    var items: [Int] = []
    var task: Int?
  }

  fileprivate struct Entry: Hashable {
    let key: Key
    // Which of the lists it had.
    let list: Int
    // Which of that list's items were checked off, each before those beneath it, four to each hexadecimal
    // digit, the first of them in the digit's lowest bit.
    let checked: String
  }

  private var texts: [String] = []
  private var tasks: [UUID] = []
  // The items that a turn had, in order.
  private var lists: [[Place]] = []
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
    let list = items.map { item in
      Place(
        text: Self.place(of: item.text, in: &texts),
        items: item.items.map { Self.place(of: $0.text, in: &texts) },
        task: item.task.map { Self.place(of: $0, in: &tasks) }
      )
    }
    entries.append(
      Entry(key: key, list: Self.place(of: list, in: &lists), checked: Self.digits(items))
    )
  }

  // Says which of a project's tasks those with these texts are, where nothing says yet.
  public mutating func identify(_ ids: [String: UUID]) {
    let named = Dictionary(
      uniqueKeysWithValues: texts.enumerated()
        .compactMap { place, text in ids[text].map { (place, $0) } }
    )
    for list in lists.indices {
      for item in lists[list].indices where lists[list][item].task == nil {
        guard let id = named[lists[list][item].text] else { continue }
        lists[list][item].task = Self.place(of: id, in: &tasks)
      }
    }
  }

  public func contains(_ task: UUID) -> Bool { tasks.contains(task) }

  // Leaves nothing of these tasks, nor of a turn that has nothing else to tell.
  public mutating func remove(_ gone: Set<UUID>) {
    guard !gone.isDisjoint(with: tasks) else { return }
    var rest = ItemHistory()
    for (key, items) in turns {
      let left = items.filter { item in item.task.map { !gone.contains($0) } ?? true }
      switch key {
      case .done where left.isEmpty: continue
      case .missed where !left.contains(where: \.hasChecks): continue
      default: rest.add(key, left)
      }
    }
    self = rest
  }

  // Checks off what these have checked, by their texts, in a missed turn that is here already. Two of its
  // items can have the same text, and one that is checked off already is taken to be the one meant.
  public mutating func check(_ found: [Item], onMissed day: Day) {
    guard let index = entries.firstIndex(where: { $0.key == .missed(day) }) else { return }
    let items = Self.checking(found, in: items(of: entries[index]))
    entries[index] = Entry(
      key: .missed(day),
      list: entries[index].list,
      checked: Self.digits(items)
    )
  }

  private static func checking(_ found: [Item], in items: [Item]) -> [Item] {
    var rest = found.filter(\.hasChecks)
    var items = items
    let places =
      items.indices.filter { items[$0].isChecked } + items.indices.filter { !items[$0].isChecked }
    for place in places {
      let item = items[place]
      guard let match = rest.firstIndex(where: { $0.canBe(item) }) else { continue }
      let other = rest.remove(at: match)
      items[place] = Item(
        text: item.text,
        isChecked: item.isChecked || other.isChecked,
        items: checking(other.items, in: item.items),
        task: item.task ?? other.task
      )
    }
    return items
  }

  // Takes out the turn that was done at a time.
  public mutating func removeDone(at time: Int) {
    if let index = entries.lastIndex(where: { $0.key == .done(time) }) { entries.remove(at: index) }
  }

  private func items(of entry: Entry) -> [Item] {
    var checks =
      entry.checked.compactMap(\.hexDigitValue)
      .flatMap { digit in (0..<4).map { digit >> $0 & 1 == 1 } }[...]
    func item(_ place: Place) -> Item {
      let isChecked = checks.removeFirst()
      return Item(
        text: texts[place.text],
        isChecked: isChecked,
        items: place.items.map { item(Place(text: $0)) },
        task: place.task.map { tasks[$0] }
      )
    }
    return lists[entry.list].map(item)
  }

  // An entry's digits for whether each of its items was checked off.
  private static func digits(_ items: [Item]) -> String {
    let checked = items.flatMap { [$0.isChecked] + $0.items.map(\.isChecked) }
    return stride(from: 0, to: checked.count, by: 4)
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
    guard case .object(let members) = value, members.keys.allSatisfy(Self.members.contains),
      case .array(let texts)? = members["texts"], case .array(let lists)? = members["lists"],
      case .array(let turns)? = members["turns"],
      case .array(let tasks) = members["tasks"] ?? .array([])
    else { return nil }
    for task in tasks {
      guard case .string(let text) = task, let id = UUID(uuidString: text) else { return nil }
      self.tasks.append(id)
    }
    for text in texts {
      guard case .string(let text) = text else { return nil }
      self.texts.append(text)
    }
    for list in lists {
      guard case .array(let items) = list else { return nil }
      var places: [Place] = []
      for item in items {
        guard let place = Place(item),
          ([place.text] + place.items).allSatisfy(self.texts.indices.contains),
          place.task.map(self.tasks.indices.contains) ?? true
        else { return nil }
        places.append(place)
      }
      self.lists.append(places)
    }
    for turn in turns {
      guard let entry = Entry(turn), self.lists.indices.contains(entry.list) else { return nil }
      let count = self.lists[entry.list].reduce(0) { $0 + 1 + $1.items.count }
      guard entry.checked.count == (count + 3) / 4 else { return nil }
      entries.append(entry)
    }
  }

  private static let members: Set<String> = ["texts", "lists", "turns", "tasks"]

  // Without a task's ID, as a build from before those reads it.
  public var value: FieldValue {
    var members: [String: JSONValue] = [
      "texts": .array(texts.map(JSONValue.string)),
      "lists": .array(lists.map { .array($0.map(\.json)) }),
      "turns": .array(entries.map(\.json)),
    ]
    if !tasks.isEmpty { members["tasks"] = .array(tasks.map { .string($0.uuidString) }) }
    return .object(members)
  }
}

extension ItemHistory.Place {
  // The place of its text or, with items beneath it, that and theirs, such as `[3, [4, 5]]`. That of its task, if
  // it has one, comes last, such as `[3, [4, 5], 0]`.
  fileprivate init?(_ json: JSONValue) {
    switch json {
    case .integer(let text): self.init(text: text)
    case .array(let parts):
      guard 2...3 ~= parts.count, case .integer(let text) = parts[0],
        case .array(let items) = parts[1]
      else { return nil }
      self.init(text: text)
      if parts.count == 3 {
        guard case .integer(let task) = parts[2] else { return nil }
        self.task = task
      }
      for item in items {
        guard case .integer(let place) = item else { return nil }
        self.items.append(place)
      }
    default: return nil
    }
  }

  fileprivate var json: JSONValue {
    guard !items.isEmpty || task != nil else { return .integer(text) }
    let beneath = JSONValue.array(items.map(JSONValue.integer))
    return .array([.integer(text), beneath] + (task.map { [.integer($0)] } ?? []))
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
