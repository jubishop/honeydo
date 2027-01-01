import AppSync
import AppSyncPhone
import Foundation
import HoneydoSync
import Observation
import Synchronization
import Testing

@testable import HoneydoKit

// Noon on Friday, December 25, 2026, in Los Angeles.
let noon = Date(timeIntervalSince1970: 1_798_228_800)
let hour: TimeInterval = 3600

// Where the tests' phones are, unless one says otherwise.
let losAngeles = calendar("America/Los_Angeles")

let everyTwoHours = RemindInterval(every: 2, .hour, zone: losAngeles.timeZone.identifier)

let testNames = PersonNames(owner: "Alex", second: "Sam")

func calendar(_ zone: String) -> Calendar {
  guard let timeZone = TimeZone(identifier: zone) else { fatalError("No time zone \(zone)") }
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = timeZone
  calendar.locale = Locale(identifier: "en_US")
  return calendar
}

func milliseconds(_ date: Date) -> Int { Int(date.timeIntervalSince1970 * 1000) }

func day(_ text: String) throws -> Due { .day(try #require(Day(text))) }

// A time source that a test sets.
final class FakeTime: Sendable {
  private let date = Mutex(noon)

  var source: TimeSource { TimeSource { [self] in now } }
  var now: Date { date.withLock { $0 } }

  func advance(by seconds: TimeInterval) {
    date.withLock { $0 += seconds }
  }
}

// Runs `body` with a directory that it removes afterward.
@discardableResult
func withTemporaryDirectory<Result>(_ body: (URL) throws -> Result) throws -> Result {
  let directory = temporaryDirectory()
  defer { remove(directory) }
  return try body(directory)
}

private func temporaryDirectory() -> URL {
  URL.temporaryDirectory.appending(path: "HoneydoKitTests-\(UUID().uuidString)")
}

private func remove(_ directory: URL) {
  guard FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)) else {
    return
  }
  do {
    try FileManager.default.removeItem(at: directory)
  } catch {
    Issue.record(error, "Could not remove \(directory)")
  }
}

// Runs `body` with a household on a fresh database, on a phone that Alex, the owner, uses unless
// `person` says otherwise. With nil, nobody has chosen who uses it.
@discardableResult
func withHousehold<Result>(
  _ person: Person? = .owner,
  _ body: (Household, FakeTime) throws -> Result
) throws -> Result {
  try withTemporaryDirectory { directory in
    let time = FakeTime()
    return try body(try household(person, in: directory, at: time), time)
  }
}

// The same for a test that waits, on Alex's phone.
@MainActor
func withAsyncHousehold(_ body: @MainActor (Household) async throws -> Void) async throws {
  let directory = temporaryDirectory()
  defer { remove(directory) }
  try await body(try household(.owner, in: directory, at: FakeTime()))
}

private func household(
  _ person: Person?,
  in directory: URL,
  at time: FakeTime
) throws -> Household {
  let household = try Household(
    database: AppDatabase(directory: directory),
    device: UUID(),
    time: time.source,
    calendar: losAngeles
  )
  if let person { try household.choose(person) }
  return household
}

// Waits until `condition`, which reads a model, holds, or the test is cancelled.
@MainActor
func until(_ condition: @escaping @MainActor () -> Bool) async {
  while !condition(), !Task.isCancelled {
    let (changes, change) = AsyncStream.makeStream(of: Void.self)
    withObservationTracking {
      _ = condition()
    } onChange: {
      change.finish()
    }
    for await _ in changes {}
  }
}

extension Household {
  func list(_ person: Person) throws -> TaskList {
    try store.read { db in try list(of: person, in: db) }
  }

  // The titles of the open tasks on a person's list, from the top.
  func open(_ person: Person) throws -> [String] { try list(person).open.map(\.title) }

  func upcoming(_ person: Person) throws -> [String] { try list(person).upcoming.map(\.title) }

  func completed(_ person: Person) throws -> [String] { try list(person).completed.map(\.title) }

  // The deleted tasks on a person's list that can be put back.
  func deleted(_ person: Person) throws -> [DeletedTask] { try list(person).deleted }

  // The task with this title on either list.
  func task(_ title: String) throws -> TaskItem {
    let tasks = try Person.allCases.flatMap { try list($0).all }
    return try #require(tasks.first { $0.title == title }, "No task \(title)")
  }

  func record(_ title: String) throws -> SyncRecord {
    let id = try task(title).id
    return try #require(try store.read { db in try RecordColumns.fetch(.task, id: id, in: db) })
  }

  // What the app asks before it skips or deletes a task.
  func skipQuestion(for task: TaskItem) throws -> SkipQuestion? {
    skipQuestion(for: task, in: try store.read(chains))
  }

  func deletion(of task: TaskItem) throws -> DeletionQuestion {
    deletion(of: task, in: try store.read(chains))
  }

  // Skips the turn that a task is on, as someone who says yes at once does.
  func skip(_ task: TaskItem) throws { try skip(#require(try skipQuestion(for: task))) }

  // Has checking a task off schedule another, by the ID of its template, as the form does, or nothing for nil.
  func pick(_ template: UUID?, for task: TaskItem, days: Int = 3) throws {
    let opened = try draft(of: task)
    var draft = opened
    draft.repeats = template.map { _ in
      RepeatRule(every: days, .done(.day), zone: losAngeles.timeZone.identifier)
    }
    draft.picked = template
    try save(draft, over: opened, to: task.id)
  }

  // The same for two tasks by their titles, as they are on a list.
  func schedule(_ picked: String, after title: String, days: Int = 3) throws {
    try pick(record(picked).templateID, for: task(title), days: days)
  }

  // The template with this title on either list.
  func template(_ title: String) throws -> TaskItem {
    let templates = try Person.allCases.flatMap { try list($0).templates }
    return try #require(templates.first { $0.title == title }, "No template \(title)")
  }

  // What waits in Upcoming, with what each template's row says it waits for.
  func waiting(_ person: Person = .owner) throws -> [String] {
    try list(person).upcomingRows
      .map { row in
        switch row {
        case .task(let task): task.title
        case .template(let row): "\(row.template.title): \(row.wait.label)"
        }
      }
  }

  // Adds a task, to the list of whoever uses the phone unless `list` says otherwise.
  func add(
    _ title: String,
    to list: Person = .owner,
    note: String = "",
    start: Due? = nil,
    due: Due? = nil,
    isPrivate: Bool = false
  ) throws {
    var draft = TaskDraft(list: list)
    draft.title = title
    draft.note = note
    draft.start = start
    draft.due = due
    draft.isPrivate = isPrivate
    try add(draft)
  }

  // Saves a change to a task as the form does.
  func edit(_ title: String, _ change: (inout TaskDraft) -> Void) throws {
    let task = try task(title)
    let opened = try draft(of: task)
    var draft = opened
    change(&draft)
    try save(draft, over: opened, to: task.id)
  }

  // What the form holds once whoever uses the phone opens a task.
  func draft(of task: TaskItem) throws -> TaskDraft {
    TaskDraft(task, for: try #require(try store.read(Household.person)))
  }

  // Has a task arrive from the other person's phone.
  func receive(_ title: String, _ values: [FieldName: FieldValue]) throws {
    let phone = UUID()
    let clock = SyncClock(time: milliseconds(now) - 60_000, counter: 0, phone: phone)
    let all = values.merging([.title: .string(title)]) { $1 }
    try store.receive([
      SyncRecord(type: .task, id: UUID(), fields: all.mapValues { SyncField($0, clock: clock) })
    ])
  }

  // Has a task that Sam assigned to Alex arrive.
  func receiveAssigned(_ title: String, _ values: [FieldName: FieldValue] = [:]) throws {
    let assignment: [FieldName: FieldValue] = [
      .list: .id(Person.owner.id), .assignedBy: .id(Person.second.id),
      .position: .string("1000000000000000001"),
    ]
    try receive(title, assignment.merging(values) { $1 })
  }

  // Has a task of Sam's own arrive.
  func receiveSams(_ title: String, _ values: [FieldName: FieldValue] = [:]) throws {
    let own: [FieldName: FieldValue] = [
      .list: .id(Person.second.id), .position: .string("1000000000000000001"),
    ]
    try receive(title, own.merging(values) { $1 })
  }
}

// The fields of a record that carry the clock of its latest write.
extension SyncRecord {
  var latestFields: Set<FieldName> {
    let latest = fields.values.map(\.clock).max()
    return Set(fields.filter { $0.value.clock == latest }.keys)
  }
}

// A seeded generator, so a generated case that fails fails the same way on every run.
struct SplitMix64: RandomNumberGenerator {
  private var state: UInt64

  init(seed: UInt64) {
    state = seed
  }

  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var value = state
    value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
    value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
    return value ^ (value >> 31)
  }
}
