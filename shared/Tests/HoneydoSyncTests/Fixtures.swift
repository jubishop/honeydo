import AppSync
import Foundation
import HoneydoSync
import Testing

func uuid(_ text: String) -> UUID {
  guard let id = UUID(uuidString: text) else { fatalError("\(text) is not a UUID") }
  return id
}

// Milliseconds since the Unix epoch, this many minutes into the tests' day.
func time(_ minute: Int) -> Int { 1_798_156_800_000 + minute * 60_000 }

// The place on top of a list that a new, assigned, or dragged task takes at that minute:
// the time's 13 digits, then six more, which tell apart tasks placed by one action.
func onTop(at minute: Int, _ rest: Int = 500_001) -> FieldValue {
  .string("\(time(minute))\(rest)")
}

// Each install of the app in the tests, on a phone of its own.
enum Install: CaseIterable {
  case owners
  case seconds
  // Another phone of the second person's.
  case secondsOther

  var person: Person {
    switch self {
    case .owners: .owner
    case .seconds, .secondsOther: .second
    }
  }

  var id: UUID {
    switch self {
    case .owners: uuid("1A000000-0000-4000-8000-000000000000")
    case .seconds: uuid("2B000000-0000-4000-8000-000000000000")
    case .secondsOther: uuid("3C000000-0000-4000-8000-000000000000")
    }
  }
}

// One install's copy of the tasks it may see, and its writes that haven't reached the server.
struct Phone {
  let install: Install
  fileprivate(set) var tasks: [UUID: SyncRecord] = [:]
  fileprivate var waiting: [SyncRecord] = []

  // One action's write to a task, whether or not the phone holds it.
  mutating func write(_ task: UUID, at minute: Int, _ values: [FieldName: FieldValue]) {
    let clock = SyncClock(time: time(minute), counter: 0, phone: install.id)
    let fields = values.mapValues { SyncField($0, clock: clock) }
    tasks[task, default: SyncRecord(type: .task, id: task)].merge(fields)
    waiting.append(SyncRecord(type: .task, id: task, fields: fields))
  }

  // Adds a task to its person's own list.
  mutating func add(
    _ task: UUID,
    _ title: String,
    at minute: Int,
    _ others: [FieldName: FieldValue] = [:]
  ) {
    let values: [FieldName: FieldValue] = [
      .title: .string(title), .list: .id(install.person.id), .position: onTop(at: minute),
    ]
    write(task, at: minute, values.merging(others) { $1 })
  }

  // Assigns a task to the other person, or assigns it back, with the switches given on and the others off.
  // A new task needs a title too.
  mutating func assign(
    _ task: UUID,
    to person: Person,
    at minute: Int,
    _ others: [FieldName: FieldValue] = [:]
  ) {
    let values: [FieldName: FieldValue] = [
      .list: .id(person.id), .assignedBy: .id(install.person.id), .markedPrivate: .bool(false),
      .position: onTop(at: minute), .notifyWhenStarts: .bool(false),
      .notifyWhenDue: .bool(false), .notifyAt: .null, .remindEvery: .null,
      .notifyNow: .bool(false), .notifyWhenDone: .bool(false), .snoozedUntil: .null,
    ]
    write(task, at: minute, values.merging(others) { $1 })
  }

  mutating func complete(_ task: UUID, at minute: Int) {
    write(
      task,
      at: minute,
      [.completedAt: .integer(time(minute)), .completedBy: .id(install.person.id)]
    )
  }

  // Moves a task to its person's own list, with what else the form holds.
  mutating func take(
    _ task: UUID,
    at minute: Int,
    _ others: [FieldName: FieldValue] = [:]
  ) {
    assign(task, to: install.person, at: minute, others)
  }

  mutating func delete(_ task: UUID, at minute: Int) {
    write(task, at: minute, [.deleted: .bool(true), .deletedBy: .id(install.person.id)])
  }

  // Puts a deleted task back.
  mutating func restore(_ task: UUID, at minute: Int) {
    write(task, at: minute, [.deleted: .bool(false)])
  }

  // The titles of the open tasks on a person's list, in the order this phone shows them.
  func open(_ person: Person) -> [String] {
    shown(person).filter { $0.integer(.completedAt) == nil }.map { $0.string(.title) }
  }

  // The titles of the completed tasks on a person's list.
  func completed(_ person: Person) -> [String] {
    shown(person).filter { $0.integer(.completedAt) != nil }.map { $0.string(.title) }
  }

  private func shown(_ person: Person) -> [SyncRecord] {
    tasks.values
      .filter { $0.fields[.title] != nil && $0.id(.list) == person.id && !$0.deleted }
      .sorted {
        ($0.string(.position), $0.id.uuidString) > ($1.string(.position), $1.id.uuidString)
      }
  }
}

// The household's phones and its server, whose copy each sync brings a phone in step with.
struct Household {
  private(set) var server: [UUID: SyncRecord] = [:]
  private var phones = Dictionary(
    uniqueKeysWithValues: Install.allCases.map { ($0, Phone(install: $0)) }
  )

  subscript(install: Install) -> Phone {
    get { phones[install] ?? Phone(install: install) }
    set { phones[install] = newValue }
  }

  // Each phone in turn pushes its writes, then takes what its person's feed carries. Each then
  // does so again, to hear of what the later ones pushed. Every phone then holds exactly the
  // server's copy of what its person may see.
  mutating func sync(
    _ installs: [Install] = Install.allCases,
    sourceLocation: SourceLocation = #_sourceLocation
  ) throws {
    for install in installs + installs {
      try push(self[install].waiting)
      self[install].waiting = []
      for (id, task) in server {
        if isCarried(task, to: install.person) {
          self[install].tasks[id, default: SyncRecord(type: .task, id: id)].merge(task.fields)
        } else {
          self[install].tasks[id] = nil
        }
      }
    }
    for install in installs {
      let visible = server.filter { isCarried($0.value, to: install.person) }
      #expect(self[install].tasks == visible, "\(install)", sourceLocation: sourceLocation)
    }
  }

  // Merges writes as the server does, throwing the reason it would refuse one.
  private mutating func push(_ writes: [SyncRecord]) throws {
    for write in writes {
      let pushed = try SyncRecord(pushed: WireRecord(write), in: honeydo)
      try pushed.validate(against: server[write.id])
      server[write.id, default: SyncRecord(type: .task, id: write.id)].merge(pushed.fields)
    }
  }
}

// Whether the feed that a person's phones read carries a task.
func isCarried(_ task: SyncRecord, to person: Person) -> Bool {
  guard let feed = honeydo.feeds.name(for: person.id) else { return false }
  return honeydo.feeds.carries(task, in: feed)
}
