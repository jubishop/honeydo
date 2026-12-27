import Crypto
import Foundation
import HTTPTypes
import HoneydoServer
import Hummingbird
import Logging
import NIOCore
import ServiceLifecycle
import Synchronization

// A stand-in for both of Apple's push hosts on this machine, for tests of the server and of phones
// that sync with it. It keeps what it gets, and answers as a test says.
public final class FakeAPNs: Sendable {
  public enum Host: String, Sendable {
    case sandbox
    case production
  }

  // A push that the server sent.
  public struct Received: Sendable {
    public let host: Host
    public let token: String
    // Its headers, by name.
    public let headers: [String: String]
    // Its payload's JSON.
    public let payload: String

    private struct Payload: Decodable {
      struct APS: Decodable {
        struct Alert: Decodable {
          let title: String
          let body: String
        }

        let alert: Alert?
        let badge: Int?
        let category: String?
      }

      let aps: APS
      let taskID: String?
      let turn: String?
      let written: Int?
    }

    private var decoded: Payload? {
      do {
        return try JSONDecoder().decode(Payload.self, from: Data(payload.utf8))
      } catch {
        return nil
      }
    }

    // Nil for a push of only the badge.
    public var title: String? { decoded?.aps.alert?.title }
    public var body: String? { decoded?.aps.alert?.body }
    public var badge: Int? { decoded?.aps.badge }
    public var category: String? { decoded?.aps.category }
    public var taskID: String? { decoded?.taskID }
    // The date of a repeating task's turn.
    public var turn: String? { decoded?.turn }
    // When that was written.
    public var written: Int? { decoded?.written }
  }

  public enum Answer: Sendable {
    case status(Int, reason: String? = nil)
    // None, for as long as the server waits.
    case never
  }

  // The server's settings for signing, with a key of the test's own.
  public let settings: [String: String]
  // The key that checks what it signed.
  public let publicKey: P256.Signing.PublicKey

  private struct State {
    var received: [Received] = []
    var answer: @Sendable (Received) -> Answer = { _ in .status(200) }
    var watches: [AsyncStream<Void>.Continuation] = []
  }

  private let state = Mutex(State())

  public init() {
    let key = P256.Signing.PrivateKey()
    publicKey = key.publicKey
    settings = [
      "APPLE_TEAM_ID": "TEAM123456", "APNS_KEY_ID": "KEY1234567",
      "APNS_PRIVATE_KEY": key.derRepresentation.base64EncodedString(),
    ]
  }

  // The pushes so far, oldest first, whatever their answers were.
  public var received: [Received] { state.withLock { $0.received } }

  // Answers each push from now on as `answer` says.
  public func answer(_ answer: @escaping @Sendable (Received) -> Answer) {
    state.withLock { $0.answer = answer }
  }

  // Returns the first push that `isWanted` picks, once it has come, or nil when the test's time is
  // up.
  public func first(_ isWanted: (Received) -> Bool) async -> Received? {
    while !Task.isCancelled {
      let (arrivals, arrival) = AsyncStream.makeStream(of: Void.self)
      let found = state.withLock { state -> Received? in
        if let push = state.received.first(where: isWanted) { return push }
        state.watches.append(arrival)
        return nil
      }
      if let found { return found }
      for await _ in arrivals {}
    }
    return nil
  }

  // Runs `body` while both hosts answer.
  public func run<Value: Sendable>(
    _ body: @Sendable (APNsHosts) async throws -> Value
  ) async throws -> Value {
    let (ports, port) = AsyncStream.makeStream(of: Int.self)
    var logger = Logger(label: "FakeAPNs")
    // Ending it while the server keeps a connection open logs errors.
    logger.logLevel = .critical
    let application = Application(
      router: router(),
      configuration: .init(address: .hostname("127.0.0.1", port: 0)),
      onServerRunning: { channel in
        if let number = channel.localAddress?.port { port.yield(number) }
        port.finish()
      },
      logger: logger
    )
    let services = ServiceGroup(services: [application], logger: logger)
    return try await withThrowingTaskGroup(of: Void.self) { group in
      group.addTask { try await services.run() }
      var iterator = ports.makeAsyncIterator()
      guard let port = await iterator.next() else { throw CancellationError() }
      let hosts = APNsHosts(
        sandbox: "http://127.0.0.1:\(port)/sandbox",
        production: "http://127.0.0.1:\(port)/production"
      )
      defer { group.cancelAll() }
      return try await body(hosts)
    }
  }

  private func router() -> Router<BasicRequestContext> {
    let router = Router()
    router.post("/:host/3/device/:token") { [self] request, context in
      guard let host = context.parameters.get("host").flatMap(Host.init(rawValue:)),
        let token = context.parameters.get("token")
      else { throw HTTPError(.notFound) }
      let body = try await request.body.collect(upTo: 1_048_576)
      let push = Received(
        host: host,
        token: token,
        headers: Dictionary(
          request.headers.map { ($0.name.canonicalName, $0.value) },
          uniquingKeysWith: { first, _ in first }
        ),
        payload: String(buffer: body)
      )
      switch receive(push) {
      case .status(let status, let reason):
        let body = reason.map { ByteBuffer(string: "{\"reason\":\"\($0)\"}") } ?? ByteBuffer()
        return Response(status: .init(code: status), body: .init(byteBuffer: body))
      case .never:
        try await Task.sleep(for: .seconds(3600))
        throw HTTPError(.gatewayTimeout)
      }
    }
    return router
  }

  private func receive(_ push: Received) -> Answer {
    let (answer, watches) = state.withLock { state in
      state.received.append(push)
      defer { state.watches = [] }
      return (state.answer, state.watches)
    }
    for watch in watches { watch.finish() }
    return answer(push)
  }
}
