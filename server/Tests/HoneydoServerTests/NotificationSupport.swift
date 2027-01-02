import AppSync
import AppSyncServer
import FakeAPNs
import Foundation
import HTTPTypes
import HoneydoSync
import Hummingbird
import HummingbirdTesting
import NIOCore
import Synchronization
import Testing

@testable import HoneydoServer

let minute = 60_000
let hour = 60 * minute
let day = 24 * hour

// Noon on Friday, December 25, 2026, in Los Angeles, in milliseconds since the Unix epoch.
let noon = 1_798_228_800_000

// The server's time, which passes only when a test moves it.
final class TestClock: ServerClock {
  private struct Sleep {
    let duration: Duration
    let end: Int
    let continuation: CheckedContinuation<Void, any Error>
  }

  private struct State {
    var time = noon
    var sleeps: [UUID: Sleep] = [:]
    var watches: [AsyncStream<Void>.Continuation] = []
  }

  private let state = Mutex(State())

  var time: Int { state.withLock { $0.time } }
  var now: Date { Date(timeIntervalSince1970: Double(time) / 1000) }

  func sleep(for duration: Duration) async throws {
    try Task.checkCancellation()
    guard duration > .zero else { return }
    let id = UUID()
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation {
        (continuation: CheckedContinuation<Void, any Error>) in
        let watches = state.withLock { state -> [AsyncStream<Void>.Continuation]? in
          // Cancelled before it was among the sleeps, `onCancel` found nothing to end.
          guard !Task.isCancelled else { return nil }
          let length = Int(duration / .milliseconds(1))
          state.sleeps[id] = Sleep(
            duration: duration,
            end: state.time + length,
            continuation: continuation
          )
          defer { state.watches = [] }
          return state.watches
        }
        guard let watches else {
          continuation.resume(throwing: CancellationError())
          return
        }
        for watch in watches { watch.finish() }
      }
    } onCancel: {
      let sleep = state.withLock { $0.sleeps.removeValue(forKey: id) }
      sleep?.continuation.resume(throwing: CancellationError())
    }
  }

  func advance(to time: Int) {
    let ended = state.withLock { state in
      state.time = time
      let ended = state.sleeps.filter { $0.value.end <= time }
      for id in ended.keys { state.sleeps.removeValue(forKey: id) }
      return Array(ended.values)
    }
    for sleep in ended { sleep.continuation.resume() }
  }

  // Returns once a sleep is this long, or the test's time is up.
  func sleeps(for duration: Duration) async { await sleeps { $0.contains(duration) } }

  // Returns once the sleeps under way are as `isWanted` says, or the test's time is up.
  func sleeps(_ isWanted: ([Duration]) -> Bool) async {
    while !Task.isCancelled {
      let (changes, change) = AsyncStream.makeStream(of: Void.self)
      let found = state.withLock { state in
        if isWanted(state.sleeps.values.map(\.duration)) { return true }
        state.watches.append(change)
        return false
      }
      if found { return }
      for await _ in changes {}
    }
  }
}

// The failures that a server reports.
struct Reports {
  private final class Envelopes: SentryTransport {
    let sent = Mutex<[String]>([])

    func send(_ envelope: Data, to target: SentryTarget) async throws {
      sent.withLock { $0.append(String(bytes: envelope, encoding: .utf8) ?? "") }
    }
  }

  private let envelopes: Envelopes
  // The reporter that sends them here.
  let reporter: FailureReporter

  // Everything that Sentry would get.
  var text: String {
    get async {
      await reporter.flush()
      return envelopes.sent.withLock { $0.joined(separator: "\n") }
    }
  }

  init() {
    let envelopes = Envelopes()
    self.envelopes = envelopes
    reporter = FailureReporter(
      sentry: SentryTarget(dsn: "https://key@example.com/1"),
      transport: envelopes
    )
  }
}

// A server's files, the time, and Apple's stand-in, which outlast each run of the server.
struct NotifiedHousehold {
  let directory: URL
  let clock = TestClock()
  let apns = FakeAPNs()
  // Ann and Ben's phones, by install ID.
  let ids = (ann: UUID(), ben: UUID(), marker: UUID())

  // Runs `body` with a new household.
  static func with(_ body: (NotifiedHousehold) async throws -> Void) async throws {
    try await withServerDirectory { try await body(NotifiedHousehold(directory: $0)) }
  }

  // Runs `body` while the server does. Without `hasKey`, it has none of Apple's settings.
  func session(
    hasKey: Bool = true,
    reports: Reports = Reports(),
    _ body: @Sendable (Run) async throws -> Void
  ) async throws {
    try await apns.run { [self] hosts in
      let environment = names.merging(hasKey ? apns.settings : [:]) { $1 }
      let server = try HoneydoServer(
        ServerSettings(prefix: "HONEYDO", environment: environment),
        pushesTo: hosts
      )
      var configuration = configuration(in: directory, clock: clock)
      configuration.reporter = reports.reporter
      try await buildApplication(server, configuration)
        .test(.router) { client in
          try await body(Run(household: self, client: client))
        }
    }
  }

  // Gives the feeds new IDs, as restoring a backup does, while the server is stopped.
  func rotate() async throws {
    let server = try HoneydoServer(ServerSettings(prefix: "HONEYDO", environment: names))
    _ = try await rotateFeeds(
      of: server,
      databasePath: configuration(in: directory).databasePath,
      clock: clock
    )
  }

  // One run of the server, with a phone of Ann's and one of Ben's, both in Los Angeles.
  struct Run: Sendable {
    let clock: TestClock
    let apns: FakeAPNs
    let ann: Phone
    let ben: Phone
    // A phone of Ann's that only `sent` looks at.
    private let marker: Phone
    private let seen = Seen()

    private final class Seen: Sendable {
      let count = Mutex(0)
    }

    fileprivate init(household: NotifiedHousehold, client: any TestClientProtocol) {
      clock = household.clock
      apns = household.apns
      ann = Phone(client, .owner, id: household.ids.ann)
      ben = Phone(client, .second, id: household.ids.ben)
      marker = Phone(client, .owner, id: household.ids.marker)
      seen.count.withLock { $0 = household.apns.received.count }
    }

    // Registers both phones, as opening the app does.
    func register() async throws {
      for phone in [ann, ben] {
        #expect(try await phone.register().status == .noContent)
      }
    }

    func advance(by time: Int) { clock.advance(to: clock.time + time) }

    // What Apple got for the two phones since the last look, in order of its text, once the server
    // has nothing left to send: a notification as "Ann: <title> / <body> (<badge>)", and a badge
    // alone as "Ann: (<badge>)".
    //
    // The server sends one more to a phone of the test's own, for whatever led up to it is sent by
    // then, or on its way.
    func sent() async throws -> [String] {
      try await pushes()
        .map { push in
          let name = push.token == ann.token ? "Ann" : push.token == ben.token ? "Ben" : push.token
          let badge = push.badge.map(String.init) ?? "none"
          guard let title = push.title, let body = push.body else { return "\(name): (\(badge))" }
          return "\(name): \(title) / \(body) (\(badge))"
        }
        .sorted()
    }

    func expectSent(
      _ expected: [String],
      sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
      let sent = try await sent()
      #expect(sent == expected, sourceLocation: sourceLocation)
    }

    func pushes() async throws -> [FakeAPNs.Received] {
      #expect(try await marker.register().status == .noContent)
      // The marker goes to Ann's phone too, where it would carry a badge that is about to go alone.
      await senderRests()
      let title = "Marker \(UUID().uuidString)"
      let task = UUID()
      try await ben.assign(task, title, to: .owner, at: clock.time, [.notifyNow: .bool(true)])
      _ = await apns.first { $0.token == marker.token && $0.body == title }
      await senderRests()
      #expect(try await ben.push(ben.write(task, at: clock.time, [.deleted: .bool(true)])).isEmpty)
      let received = apns.received
      let last = seen.count.withLock { count in
        defer { count = received.count }
        return count
      }
      return received[last...]
        .filter { $0.token != marker.token && $0.body?.hasPrefix("Marker") != true }
    }

    // Returns once the server waits for a next time or commit, which it does apart from its two daily
    // sweeps and Apple's answers, since a registered phone always has a next midnight.
    private func senderRests() async {
      await clock.sleeps { $0.count { $0 != APNs.timeout } > 2 }
    }
  }
}

extension Phone {
  static let topic = "com.artisanalsoftware.Honeydo"

  // The token Apple gives this install.
  var token: String {
    (id.uuidString + id.uuidString).lowercased().filter { $0 != "-" }
  }

  var registration: DeviceRegistration {
    DeviceRegistration(
      token: token,
      environment: .production,
      topic: Self.topic,
      timeZone: "America/Los_Angeles"
    )
  }

  func register(_ registration: DeviceRegistration? = nil) async throws -> Answer {
    try await send(
      .put,
      SyncAPI.Path.device(id),
      body: ByteBuffer(bytes: JSONEncoder().encode(registration ?? self.registration))
    )
  }

  func unregister() async throws -> Answer { try await send(.delete, SyncAPI.Path.device(id)) }

  // Pushes writes that the server must take. A later write to the same task goes in the same push, as from a
  // phone that had no connection.
  func edit(
    _ task: UUID,
    at time: Int,
    _ values: [FieldName: FieldValue],
    then later: SyncRecord? = nil
  ) async throws {
    var record = write(task, at: time, values)
    if let later { record.fields.merge(later.fields) { $1 } }
    let answer = try await push(record)
    #expect(answer.status == .ok && answer.isEmpty, "\(answer.text)")
  }

  // Adds a task to the person's own list.
  func add(
    _ task: UUID,
    _ title: String,
    at time: Int,
    _ values: [FieldName: FieldValue] = [:]
  ) async throws {
    let added: [FieldName: FieldValue] = [.title: .string(title), .list: .id(person.id)]
    try await edit(task, at: time, added.merging(values) { $1 })
  }

  // Assigns a new task, or one the person holds, whose title stays the same for nil.
  func assign(
    _ task: UUID,
    _ title: String?,
    to person: Person,
    at time: Int,
    _ values: [FieldName: FieldValue] = [:],
    then later: SyncRecord? = nil
  ) async throws {
    var assigned: [FieldName: FieldValue] = [
      .list: .id(person.id), .assignedBy: .id(self.person.id), .markedPrivate: .bool(false),
      .notifyWhenStarts: .bool(false), .notifyWhenDue: .bool(false), .notifyAt: .null,
      .remindEvery: .null, .notifyNow: .bool(false), .notifyWhenDone: .bool(false),
      .snoozedUntil: .null,
    ]
    if let title { assigned[.title] = .string(title) }
    try await edit(task, at: time, assigned.merging(values) { $1 }, then: later)
  }

  // Moves a task to the person's own list, which makes it theirs, with some of the switches it had.
  func take(
    _ task: UUID,
    at time: Int,
    _ values: [FieldName: FieldValue] = [:]
  ) async throws {
    try await assign(task, nil, to: person, at: time, values)
  }

  func complete(_ task: UUID, at time: Int) async throws {
    try await edit(
      task,
      at: time,
      [.completedAt: .integer(time), .completedBy: .id(person.id)]
    )
  }

  func delete(_ task: UUID, at time: Int) async throws {
    try await edit(task, at: time, [.deleted: .bool(true), .deletedBy: .id(person.id)])
  }

  // Puts a deleted task back.
  func restore(_ task: UUID, at time: Int) async throws {
    try await edit(task, at: time, [.deleted: .bool(false)])
  }

  // Completes a task as a build does that doesn't say who did.
  func completeUnnamed(_ task: UUID, at time: Int) async throws {
    try await edit(task, at: time, [.completedAt: .integer(time)])
  }
}

extension Answer {
  // Whether the server took every record of a push.
  var isEmpty: Bool { text == #"{"rejections":[]}"# }
}
