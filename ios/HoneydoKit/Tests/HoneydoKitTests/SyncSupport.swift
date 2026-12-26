import AppSync
import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync
import Synchronization

@testable import HoneydoKit

let testServer: SyncServer = {
  guard let url = URL(string: "https://honeydo.test"),
    let client = ClientHeader(version: "1.0", build: 7)
  else { fatalError("The tests' server needs a URL and a build") }
  return SyncServer(honeydo, url: url, appKey: "test-app-key", client: client)
}()

// A server that tells the two people's names, and syncs as its behavior says, until a test changes
// either. It keeps the paths of the requests it gets.
final class FakeHouseholdServer: HTTPTransport {
  enum Names: Sendable {
    case told(PersonNames)
    // An answer with this status and body.
    case answer(Int, String)
    // The request fails.
    case failure(URLError.Code)
  }

  // What a phone told it of where notifications go.
  struct DeviceRequest: Equatable, Sendable {
    let method: String
    let install: UUID?
    let person: UUID?
    let registration: DeviceRegistration?
  }

  private struct State {
    var names: Names
    var sync: FakeServerTransport.Behavior
    var paths: [String] = []
    // The status it answers phones' registrations with.
    var deviceStatus = 204
    var devices: [DeviceRequest] = []
    var watches: [AsyncStream<Void>.Continuation] = []
  }

  private let state: Mutex<State>

  init(_ names: Names = .told(testNames), sync: FakeServerTransport.Behavior = .accepting) {
    state = Mutex(State(names: names, sync: sync))
  }

  // How many times a phone has asked for the names.
  var asked: Int { state.withLock { $0.paths.count { $0 == SyncAPI.Path.people } } }

  var paths: [String] { state.withLock { $0.paths } }

  var devices: [DeviceRequest] { state.withLock { $0.devices } }

  // Returns once phones have sent this many registrations, or the test is cancelled.
  func registrations(_ count: Int) async -> [DeviceRequest] {
    while !Task.isCancelled {
      let (changes, change) = AsyncStream.makeStream(of: Void.self)
      let devices = state.withLock { state -> [DeviceRequest]? in
        guard state.devices.count < count else { return state.devices }
        state.watches.append(change)
        return nil
      }
      if let devices { return devices }
      for await _ in changes {}
    }
    return devices
  }

  func set(deviceStatus: Int) { state.withLock { $0.deviceStatus = deviceStatus } }

  func set(_ names: Names) { state.withLock { $0.names = names } }

  func set(sync: FakeServerTransport.Behavior) { state.withLock { $0.sync = sync } }

  func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    guard let url = request.url else { throw URLError(.badURL) }
    let (names, sync) = state.withLock { state in
      state.paths.append(url.path())
      return (state.names, state.sync)
    }
    if url.path().hasPrefix(SyncAPI.Path.devices) { return try register(request, at: url) }
    guard url.path() == SyncAPI.Path.people else {
      return try await FakeServerTransport(sync, holding: Self.dentist).send(request)
    }
    switch names {
    case .told(let names):
      let people = Person.allCases.map { PeopleResponse.NamedPerson(id: $0.id, name: names[$0]) }
      return (
        try JSONEncoder().encode(PeopleResponse(people: people)), try Self.response(200, url)
      )
    case .answer(let status, let body): return (Data(body.utf8), try Self.response(status, url))
    case .failure(let code): throw URLError(code)
    }
  }

  private func register(_ request: URLRequest, at url: URL) throws -> (Data, HTTPURLResponse) {
    let (sync, status) = state.withLock { ($0.sync, $0.deviceStatus) }
    if sync == .offline { throw URLError(.notConnectedToInternet) }
    let device = DeviceRequest(
      method: request.httpMethod ?? "",
      install: UUID(uuidString: url.lastPathComponent),
      person: request.value(forHTTPHeaderField: honeydo.headers.member)
        .flatMap(UUID.init(uuidString:)),
      registration: try request.httpBody.map {
        try JSONDecoder().decode(DeviceRegistration.self, from: $0)
      }
    )
    let watches = state.withLock { state in
      state.devices.append(device)
      defer { state.watches = [] }
      return state.watches
    }
    for watch in watches { watch.finish() }
    return (Data(), try Self.response(status, url))
  }

  // What it holds for whoever syncs: a task on Sam's list.
  private static let dentist = [
    SyncRecord(
      type: .task,
      id: UUID(),
      fields: [.title: .string("Dentist"), .list: .id(Person.second.id)]
        .mapValues { (value: FieldValue) in
          SyncField(value, clock: SyncClock(time: 1, counter: 0, phone: UUID()))
        }
    )
  ]

  private static func response(_ status: Int, _ url: URL) throws -> HTTPURLResponse {
    guard
      let response = HTTPURLResponse(
        url: url,
        statusCode: status,
        httpVersion: "HTTP/1.1",
        headerFields: nil
      )
    else { throw URLError(.badServerResponse) }
    return response
  }
}

final class RecordingReporter: SyncReporter {
  private let problems = Mutex<[SyncProblem]>([])

  var reported: [SyncProblem] { problems.withLock { $0 } }

  func report(_ problem: SyncProblem) {
    problems.withLock { $0.append(problem) }
  }
}

// What the app told its caller, in order.
@MainActor
final class Recorded<Value> {
  var values: [Value] = []
}

// Sleeps that last until the test ends them. Cancelling a sleep's task ends it too.
final class ManualSleeper: SyncSleeper {
  private struct State {
    var sleeping: [UUID: (duration: Duration, end: AsyncStream<Void>.Continuation)] = [:]
    var watches: [AsyncStream<Void>.Continuation] = []
  }

  private let state = Mutex(State())

  func sleep(for duration: Duration) async throws {
    try Task.checkCancellation()
    // SyncModel's waits of no time, such as before the launch sync.
    guard duration > .zero else { return }
    let id = UUID()
    let (ended, end) = AsyncStream.makeStream(of: Void.self)
    let watches = state.withLock { state in
      state.sleeping[id] = (duration, end)
      defer { state.watches = [] }
      return state.watches
    }
    for watch in watches { watch.finish() }
    for await _ in ended {}
    state.withLock { _ = $0.sleeping.removeValue(forKey: id) }
    try Task.checkCancellation()
  }

  // Returns once something sleeps, and for how long.
  func sleeping() async -> Duration? {
    let (began, begin) = AsyncStream.makeStream(of: Void.self)
    state.withLock { state in
      if state.sleeping.isEmpty { state.watches.append(begin) } else { begin.finish() }
    }
    for await _ in began {}
    return state.withLock { $0.sleeping.values.first?.duration }
  }

  // Returns once something sleeps for this long, or the test is cancelled.
  func sleeps(for duration: Duration) async {
    while !Task.isCancelled {
      let (began, begin) = AsyncStream.makeStream(of: Void.self)
      let isAsleep = state.withLock { state in
        if state.sleeping.values.contains(where: { $0.duration == duration }) { return true }
        state.watches.append(begin)
        return false
      }
      if isAsleep { return }
      for await _ in began {}
    }
  }

  // Ends every sleep.
  func wake() {
    let ends = state.withLock { state in
      defer { state.sleeping = [:] }
      return state.sleeping.values.map(\.end)
    }
    for end in ends { end.finish() }
  }
}

struct SteadyNetwork: NetworkMonitor {
  func paths() -> AsyncStream<Bool> {
    AsyncStream { $0.yield(true) }
  }
}

// The app on a phone of its own, whose waits the test ends, with `server` in place of the network.
@MainActor
struct TestApp {
  let model: AppModel
  let server: FakeHouseholdServer
  let reporter = RecordingReporter()
  let notifications: FakeNotificationSystem
  let time: FakeTime
  let people = Recorded<Person>()
  // The waits between tries at the names, and at telling the server where notifications go.
  let namesSleeper = ManualSleeper()
  // Sync's own waits.
  let syncSleeper = ManualSleeper()

  fileprivate init(
    _ household: Household,
    _ server: FakeHouseholdServer,
    _ notifications: FakeNotificationSystem,
    _ time: FakeTime
  ) {
    self.server = server
    self.notifications = notifications
    self.time = time
    let engine = SyncEngine(
      store: household.store,
      server: testServer,
      transport: server,
      reporter: reporter
    )
    model = AppModel(
      household: household,
      engine: engine,
      sync: SyncModel(
        store: household.store,
        engine: engine,
        sleeper: syncSleeper,
        photoSleeper: syncSleeper,
        network: SteadyNetwork()
      ),
      request: ServerRequest(server: testServer, transport: server),
      notifications: notifications,
      target: NotificationsModel.Target(environment: .sandbox, topic: "com.example.Honeydo"),
      reporter: reporter,
      sleeper: namesSleeper,
      onPerson: { [people] in people.values.append($0) }
    )
  }

  var household: Household { model.household }

  // The same phone as the app next launches, once this launch is over.
  func relaunched() -> TestApp {
    end()
    return TestApp(household, server, notifications, time)
  }

  func end() {
    model.setActive(false)
    model.sync.stop()
  }
}

// A household to sync, on a new phone or one that `person` has set up. Its database is in memory, on
// one queue. A test's main thread has a lower priority than the engine's reads, which would wait on
// it in the app's pool of readers, a priority inversion that bin/check-ios fails.
func syncingHousehold(of person: Person?, at time: FakeTime = FakeTime()) throws -> Household {
  let household = try Household(
    database: AppDatabase(writer: DatabaseQueue()),
    device: UUID(),
    time: time.source,
    calendar: losAngeles
  )
  if let person { try household.choose(person) }
  return household
}

// Runs `body` with the app on a new phone, or one that `person` has set up. Unless the test says
// otherwise, they have yet to say whether it may notify them, and will allow it.
@MainActor
func withApp(
  of person: Person? = nil,
  _ server: FakeHouseholdServer = FakeHouseholdServer(),
  notifications: FakeNotificationSystem? = nil,
  _ body: @MainActor (TestApp) async throws -> Void
) async throws {
  let time = FakeTime()
  let household = try syncingHousehold(of: person, at: time)
  if person != nil { try household.keep(testNames) }
  let app = TestApp(
    household,
    server,
    notifications ?? FakeNotificationSystem(.allowed, isDecided: false),
    time
  )
  defer { app.end() }
  try await body(app)
}

extension Household {
  // Returns once the open tasks on a person's list have these titles.
  func shows(_ titles: [String], on person: Person) async throws {
    let lists = ValueObservation.tracking { db in try list(of: person, in: db) }
      .values(in: store.writer)
    for try await list in lists where list.open.map(\.title) == titles { return }
  }
}
