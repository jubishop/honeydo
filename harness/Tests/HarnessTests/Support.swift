import AppSync
import AppSyncHarness
import AppSyncPhone
import AppSyncServer
import FakeAPNs
import Foundation
import HoneydoServer
import HoneydoSync
import Observation
import Synchronization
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
  // Whether Ann set it up.
  let isAnns: Bool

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
    isAnns = person == .owner
    guard let client = ClientHeader(version: "1.0", build: 10) else {
      fatalError("The harness's build can't name itself to the server")
    }
    self.client = client
    server = .harness(honeydo, client: client)
    engine = household.engine(for: server, over: link, reportingTo: reporter, now: now)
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
  clock: any ServerClock = SystemClock(),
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
  try await server.session([ann, ben, other], clock: clock) {
    try await body(server, ann, ben, other)
  }
  for phone in [ann, ben, other] { #expect(phone.reporter.reported.isEmpty) }
}

// Syncs the phones in this order until they agree, each settling as its app does what the others' edits left.
func converge(_ phones: [TestPhone], on server: TestServer) async throws {
  for _ in 0..<3 {
    for phone in phones {
      #expect(await phone.sync() == .synced)
      try phone.household.settleChains()
      try phone.household.settleProjects()
      try phone.household.makeOwedEntries()
    }
  }
  #expect(try await server.settle(phones[0], phones[1], phones[2]) == [])
}

// A server that sends notifications only through a stand-in for Apple.
func testServer(notifying apns: (FakeAPNs, at: APNsHosts)? = nil) throws -> TestServer {
  let people = [
    "HONEYDO_OWNER_NAME": names[.owner], "HONEYDO_SECOND_PERSON_NAME": names[.second],
  ]
  let environment = people.merging(apns?.0.settings ?? [:]) { $1 }
  return TestServer(
    try HoneydoServer(
      ServerSettings(prefix: "HONEYDO", environment: environment),
      pushesTo: apns?.at ?? .apple
    )
  )
}

// A run of a server that notifies Ann's phone and Ben's, at a time that only `clock` moves.
final class NotifiedRun: Sendable {
  let server: TestServer
  let clock: SharedClock
  let apns: FakeAPNs
  let ann: TestPhone
  let ben: TestPhone
  // Another phone of Ben's, which assigns Ann the tasks that `heard` waits for.
  fileprivate let marker: TestPhone
  // How many pushes Apple had got at the last look.
  private let seen = Mutex(0)

  fileprivate init(
    server: TestServer,
    clock: SharedClock,
    apns: FakeAPNs,
    ann: TestPhone,
    ben: TestPhone,
    marker: TestPhone
  ) {
    self.server = server
    self.clock = clock
    self.apns = apns
    self.ann = ann
    self.ben = ben
    self.marker = marker
  }

  // What the two people heard since the last look, in order of its text: a reminder with its time in
  // minutes after the phones' start, such as "Ben: Dishes, 60", or else the title alone.
  //
  // The server ends one round of sending before the next, so once a task assigned after another's
  // notification came is heard of too, it has sent everything from before.
  func heard() async throws -> [String] {
    for _ in 0..<2 {
      let title = "Marker \(UUID().uuidString)"
      try marker.write(
        UUID(),
        [
          .title: .string(title), .list: .id(Person.owner.id), .assignedBy: .id(Person.second.id),
          .notifyNow: .bool(true),
        ]
      )
      #expect(await marker.sync() == .synced)
      _ = await apns.first { $0.body == title }
    }
    let received = apns.received
    let last = seen.withLock { seen in
      defer { seen = received.count }
      return seen
    }
    return try received[last...]
      .compactMap { push in
        guard let title = push.title, push.body?.hasPrefix("Marker") == false else { return nil }
        let name = push.token == Self.token(of: ann) ? "Ann" : "Ben"
        guard push.category == PushCategory.reminder.rawValue else { return "\(name): \(title)" }
        // It goes for a day after its time.
        let expiry = try #require(push.headers["apns-expiration"].flatMap { Int($0) })
        let time = (expiry - 24 * 3600) * 1000
        return "\(name): \(title), \((time - milliseconds(PhoneTime.start)) / 60_000)"
      }
      .sorted()
  }

  // The same as the next minutes pass, half an hour at a time, since a phone that was off for longer hears only
  // the last of a task's reminders.
  func heard(over minutes: Int) async throws -> [String] {
    var heard: [String] = []
    for _ in 0..<(minutes / 30) {
      clock.advance(by: .seconds(30 * 60))
      heard += try await self.heard()
    }
    return heard
  }

  // Has the server notify a phone's person there.
  fileprivate func register(_ phone: TestPhone) async throws {
    let person = try #require(try phone.store.read(Household.person))
    let install = try #require(try phone.id())
    try await ServerRequest(server: phone.server, transport: phone.link)
      .setDevice(
        install,
        of: person,
        to: DeviceRegistration(
          token: Self.token(of: phone),
          environment: .sandbox,
          topic: "com.artisanalsoftware.Honeydo.dev",
          timeZone: "America/Los_Angeles"
        )
      )
  }

  // The token that Apple gives a phone, by who uses it.
  private static func token(of phone: TestPhone) -> String {
    String(repeating: phone.isAnns ? "aa" : "bb", count: 32)
  }
}

// Runs `body` while a new server runs, with a stand-in for Apple, a phone of Ann's, and one of
// Ben's, whose files it removes after. No phone may meet a problem.
func withNotifiedPhones(_ body: @Sendable (NotifiedRun) async throws -> Void) async throws {
  let (apns, clock) = (FakeAPNs(), SharedClock())
  let (ann, ben, marker) = (
    try TestPhone(of: .owner, now: { clock.instant }),
    try TestPhone(of: .second, now: { clock.instant }), try TestPhone(of: .second)
  )
  defer { for phone in [ann, ben, marker] { phone.remove() } }
  try await apns.run { hosts in
    let server = try testServer(notifying: (apns, at: hosts))
    defer { server.remove() }
    let run = NotifiedRun(
      server: server,
      clock: clock,
      apns: apns,
      ann: ann,
      ben: ben,
      marker: marker
    )
    try await server.session([ann, ben, marker], clock: clock) {
      try await run.register(ann)
      try await run.register(ben)
      try await body(run)
    }
  }
  for phone in [ann, ben, marker] { #expect(phone.reporter.reported.isEmpty) }
}

// What the phones' people do, through the actions the app offers.
extension TestPhone {
  func list(of person: Person) throws -> TaskList {
    try store.read { db in try household.list(of: person, in: db) }
  }

  // The titles of the open tasks on a person's list, from the top.
  func open(_ person: Person) throws -> [String] { try list(of: person).open.map(\.title) }

  // The titles of the tasks on a person's list that are still to start, the soonest first.
  func upcoming(_ person: Person) throws -> [String] {
    try list(of: person).upcoming.map(\.title)
  }

  func completed(_ person: Person) throws -> [String] {
    try list(of: person).completed.map(\.title)
  }

  // The task with this title on either list.
  func task(_ title: String) throws -> TaskItem {
    let tasks = try Person.allCases.flatMap { try list(of: $0).all }
    return try #require(tasks.first { $0.title == title }, "No task \(title)")
  }

  // Adds a task to the person's own list, or assigns it to the other.
  func add(
    _ title: String,
    to list: Person,
    due: Due? = nil,
    isPrivate: Bool = false,
    photo: PreparedPhoto? = nil,
    _ change: (inout TaskDraft) -> Void = { _ in }
  ) throws {
    var draft = TaskDraft(list: list)
    draft.title = title
    draft.due = due
    draft.isPrivate = isPrivate
    if let photo { draft.photo = .set(photo) }
    change(&draft)
    try household.add(draft)
  }

  // Changes a task in its form.
  func edit(_ title: String, _ change: (inout TaskDraft) -> Void) throws {
    let task = try task(title)
    let opened = TaskDraft(task, for: try #require(try store.read(Household.person)))
    var draft = opened
    change(&draft)
    try household.save(draft, over: opened, to: task.id)
  }

  func complete(_ title: String) throws {
    try household.setCompleted(task(title).id, true)
  }

  // Skips the turn that a task is on, as someone who says yes at once does.
  func skip(_ title: String) throws {
    let chains = try household.store.read(household.chains)
    try household.skip(#require(try household.skipQuestion(for: task(title), in: chains)))
  }

  func delete(_ title: String) throws { try household.delete(task(title).id) }

  // The titles of the deleted tasks on a person's list, the latest deleted first.
  func deleted(_ person: Person) throws -> [String] { try list(of: person).deleted.map(\.title) }

  // Puts a deleted task back, from either list.
  func restore(_ title: String) throws {
    let tasks = try Person.allCases.flatMap { try list(of: $0).deleted }
    try household.restore(
      #require(tasks.first { $0.title == title }, "No deleted task \(title)").id
    )
  }

  // Drags a task to just before another, or to the end for nil.
  func drag(_ title: String, before next: String?) throws {
    let next = try next.map { try task($0).id }
    try household.move(task(title).id, before: next)
  }

  // Writes just these fields of a task, held or not, such as a snooze until a time the test chose.
  func write(_ id: UUID, _ values: [FieldName: FieldValue]) throws {
    try store.edit { $0.write(.task, id, values) }
  }
}

extension TestPhone {
  // The app as it launches on this phone, whose person lets it notify them only with iOS's stand-in
  // for `notifications`.
  @MainActor
  func app(
    notifications: FakeNotificationSystem = FakeNotificationSystem(.denied),
    sleeper: any SyncSleeper = TaskSleeper()
  ) -> AppModel {
    AppModel(
      household: household,
      engine: engine,
      sync: SyncModel(
        store: store,
        engine: engine,
        sleeper: sleeper,
        photoSleeper: sleeper,
        network: SteadyNetwork()
      ),
      request: ServerRequest(server: server, transport: link),
      notifications: notifications,
      target: NotificationsModel.Target(
        environment: .sandbox,
        topic: "com.artisanalsoftware.Honeydo.dev"
      ),
      reporter: reporter,
      sleeper: sleeper
    )
  }
}

private struct SteadyNetwork: NetworkMonitor {
  func paths() -> AsyncStream<Bool> {
    AsyncStream { $0.yield(true) }
  }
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

// A time this many minutes after the phones' start.
func minute(_ minutes: Int) -> Date { PhoneTime.start.addingTimeInterval(Double(minutes) * 60) }

func milliseconds(_ date: Date) -> Int { Int(date.timeIntervalSince1970 * 1000) }

func every(_ count: Int, _ unit: RemindInterval.Unit) -> RemindInterval {
  RemindInterval(every: count, unit, zone: "America/Los_Angeles")
}
