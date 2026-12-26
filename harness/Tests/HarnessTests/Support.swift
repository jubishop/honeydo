import AppSync
import AppSyncHarness
import AppSyncPhone
import AppSyncServer
import Foundation
import HoneydoServer
import HoneydoSync
import Testing

@testable import HoneydoKit

typealias TestServer = HarnessServer<HoneydoServer>

// The owner is Ann, and the second person Ben.
let names = PersonNames(owner: "Ann", second: "Ben")

// One phone: its own database in a temporary directory, its time, its link to the server, and its
// sync engine.
final class TestPhone: HarnessPhone {
  let directory = URL.temporaryDirectory.appending(path: "HoneydoHarness-\(UUID().uuidString)")
  let time = PhoneTime()
  let link = ServerLink()
  let reporter = RecordingReporter()
  let household: Household
  let engine: SyncEngine
  let server: SyncServer
  let client: ClientHeader

  // A new install of the app that this person uses, or that nobody has set up for nil.
  init(
    of person: Person?,
    now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
  ) throws {
    household = try Household(
      database: AppDatabase(directory: directory),
      device: UUID(),
      time: time.source
    )
    if let person { try household.choose(person) }
    guard let client = ClientHeader(version: "1.0", build: 10) else {
      fatalError("The harness's build can't name itself to the server")
    }
    self.client = client
    server = .harness(honeydo, client: client)
    engine = SyncEngine(
      store: household.store,
      server: server,
      transport: link,
      reporter: reporter,
      now: now
    )
  }

  var store: PhoneStore { household.store }

  func remove() {
    do {
      try FileManager.default.removeItem(at: directory)
    } catch {
      Issue.record(error, "Could not remove \(directory)")
    }
  }
}

// Runs `body` while a new server runs, with a phone of Ann's and two of Ben's, whose files it
// removes after. No phone may meet a problem.
func withPhones(
  _ body:
    @Sendable (TestServer, _ ann: TestPhone, _ ben: TestPhone, _ other: TestPhone) async throws
    -> Void
) async throws {
  let server = try testServer()
  let (ann, ben, other) = (
    try TestPhone(of: .owner), try TestPhone(of: .second), try TestPhone(of: .second)
  )
  defer {
    server.remove()
    for phone in [ann, ben, other] { phone.remove() }
  }
  try await server.session([ann, ben, other]) { try await body(server, ann, ben, other) }
  for phone in [ann, ben, other] { #expect(phone.reporter.reported.isEmpty) }
}

func testServer() throws -> TestServer {
  let environment = [
    "HONEYDO_OWNER_NAME": names[.owner], "HONEYDO_SECOND_PERSON_NAME": names[.second],
  ]
  return TestServer(
    try HoneydoServer(ServerSettings(prefix: "HONEYDO", environment: environment))
  )
}

// What the phones' people do, through the actions the app offers.
extension TestPhone {
  func list(of person: Person) throws -> TaskList {
    try store.read { db in try TaskList.fetch(of: person, in: db) }
  }

  // The titles of the open tasks on a person's list, from the top.
  func open(_ person: Person) throws -> [String] { try list(of: person).open.map(\.title) }

  func completed(_ person: Person) throws -> [String] {
    try list(of: person).completed.map(\.title)
  }

  // The task with this title on either list.
  func task(_ title: String) throws -> TaskItem {
    let tasks = try Person.allCases.flatMap { person in
      let list = try list(of: person)
      return list.open + list.completed
    }
    return try #require(tasks.first { $0.title == title }, "No task \(title)")
  }

  // Adds a task to the person's own list, or assigns it to the other.
  func add(
    _ title: String,
    to list: Person,
    due: Due? = nil,
    isPrivate: Bool = false,
    photo: PreparedPhoto? = nil
  ) throws {
    var draft = TaskDraft(list: list)
    draft.title = title
    draft.due = due
    draft.isPrivate = isPrivate
    if let photo { draft.photo = .set(photo) }
    try household.add(draft)
  }

  // Changes a task in its form.
  func edit(_ title: String, _ change: (inout TaskDraft) -> Void) throws {
    let task = try task(title)
    var draft = TaskDraft(task)
    change(&draft)
    try household.save(draft, over: TaskDraft(task), to: task.id)
  }

  func complete(_ title: String) throws {
    try household.setCompleted(task(title).id, true)
  }

  // Deletes a task, or withdraws one that the person assigned.
  func delete(_ title: String) throws { try household.delete(task(title).id) }

  // Drags a task to just before another, or to the end for nil.
  func drag(_ title: String, before next: String?) throws {
    let next = try next.map { try task($0).id }
    try household.move(task(title).id, before: next)
  }

  // Writes fields of a task, held or not, that no screen writes yet, such as a snooze.
  func write(_ id: UUID, _ values: [FieldName: FieldValue]) throws {
    try store.edit { $0.write(.task, id, values) }
  }
}

// A time this many minutes after the phones' start.
func minute(_ minutes: Int) -> Date { PhoneTime.start.addingTimeInterval(Double(minutes) * 60) }

func milliseconds(_ date: Date) -> Int { Int(date.timeIntervalSince1970 * 1000) }
