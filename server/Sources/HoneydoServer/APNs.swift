import AppSyncServer
import AsyncHTTPClient
import Crypto
import Foundation
import HoneydoSync
import NIOCore
import NIOHTTP1
import Synchronization

// One request to Apple's push service (APNs).
struct Push: Sendable {
  let token: String
  let environment: PushEnvironment
  // The app's bundle ID.
  let topic: String
  let payload: Data
  let priority: Int
  // Milliseconds since the Unix epoch, after which Apple stops trying to deliver it.
  let expires: Int
  // The phone shows a later push with the same one in place of this.
  let collapseID: String
}

// What Apple made of a push.
enum PushOutcome: Sendable {
  case sent
  // The token no longer reaches the app.
  case unregistered
  // A later try can get through.
  case retry(PushFailure)
  // No try can.
  case rejected(PushFailure)
}

// Why a push didn't get through: Apple's status and reason, or the error that kept it from
// answering.
struct PushFailure: Sendable {
  var status: Int?
  var reason: String?
  var error: (any Error)?
}

// Apple's push service, by the tokens' environment.
public struct APNsHosts: Sendable {
  public var sandbox: String
  public var production: String

  public static let apple = APNsHosts(
    sandbox: "https://api.sandbox.push.apple.com",
    production: "https://api.push.apple.com"
  )

  // Tests name a stand-in's address.
  public init(sandbox: String, production: String) {
    self.sandbox = sandbox
    self.production = production
  }

  subscript(environment: PushEnvironment) -> String {
    switch environment {
    case .sandbox: sandbox
    case .production: production
    }
  }
}

// The key that signs the server's requests to Apple, and whose it is.
struct APNsCredentials: Sendable {
  enum Failure: Error {
    case missing([String])
    case invalidKey
  }

  let teamID: String
  let keyID: String
  let key: P256.Signing.PrivateKey

  // Nil without any of its settings, as in development. APNS_PRIVATE_KEY is the text of the key's
  // .p8 file, or on one line, only the base64 between its first and last lines.
  init?(_ settings: ServerSettings) throws {
    let names = ["APPLE_TEAM_ID", "APNS_KEY_ID", "APNS_PRIVATE_KEY"]
    let values = names.map { settings.value($0)?.trimmingCharacters(in: .whitespacesAndNewlines) }
    let missing = zip(names, values).filter { $1?.isEmpty ?? true }.map(\.0)
    if missing.count == names.count { return nil }
    guard missing.isEmpty, let teamID = values[0], let keyID = values[1], let text = values[2]
    else { throw Failure.missing(missing) }
    self.teamID = teamID
    self.keyID = keyID
    do {
      if text.contains("-----BEGIN") {
        key = try P256.Signing.PrivateKey(pemRepresentation: text)
      } else {
        guard let data = Data(base64Encoded: text) else { throw Failure.invalidKey }
        key = try P256.Signing.PrivateKey(derRepresentation: data)
      }
    } catch {
      // The error could quote the key.
      throw Failure.invalidKey
    }
  }

  // The token that signs requests: a JSON Web Token of the ES256 kind, dated in seconds.
  func token(at time: Int) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    let parts = [
      try encoder.encode(["alg": "ES256", "kid": keyID]),
      try encoder.encode(Claims(iss: teamID, iat: time)),
    ]
    let input = parts.map(Self.base64URL).joined(separator: ".")
    let signature = try key.signature(for: Data(input.utf8)).rawRepresentation
    return "\(input).\(Self.base64URL(signature))"
  }

  private struct Claims: Encodable {
    let iss: String
    let iat: Int
  }

  private static func base64URL(_ data: Data) -> String {
    data.base64EncodedString()
      .replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
  }
}

// The client of Apple's push service, which keeps a connection to each host. The next push opens
// another once one fails, Apple closes it, a request on it gets no answer, or it has been idle for
// 15 minutes, since an idle connection can die unnoticed.
final class APNs: Sendable {
  // Apple refuses a token over an hour old, and a new one within 20 minutes of the last.
  private static let tokenLifetime = 50 * 60
  private static let tokenMinimum = 20 * 60
  // How long Apple has to answer.
  static let timeout = Duration.seconds(10)

  private struct State {
    var client = APNs.makeClient()
    var token: (value: String, issued: Int)?
  }

  private let credentials: APNsCredentials
  private let hosts: APNsHosts
  private let clock: any ServerClock
  private let state = Mutex(State())

  init(_ credentials: APNsCredentials, hosts: APNsHosts, clock: any ServerClock) {
    self.credentials = credentials
    self.hosts = hosts
    self.clock = clock
  }

  private static func makeClient() -> HTTPClient {
    var configuration = HTTPClient.Configuration(
      redirectConfiguration: .disallow,
      connectionPool: .init(idleTimeout: .minutes(15))
    )
    // A push that can't connect waits for a later try of its own.
    configuration.connectionPool.retryConnectionEstablishment = false
    return HTTPClient(configuration: configuration)
  }

  func send(_ push: Push) async -> PushOutcome {
    let client = state.withLock { $0.client }
    do {
      let token = try token()
      let (status, reason) = try await answer(to: push, signedWith: token, through: client)
      if reason == "ExpiredProviderToken" { expire(token) }
      return Self.outcome(status, reason)
    } catch is Unanswered {
      // The connection may be dead, though nothing has said so.
      await replace(client)
      return .retry(PushFailure(error: Unanswered()))
    } catch {
      return .retry(PushFailure(error: error))
    }
  }

  // Ends its connections, after which it sends nothing.
  func close() async {
    await Self.shutDown(state.withLock { $0.client })
  }

  // No answer came in time.
  private struct Unanswered: Error {}

  // Apple's status, and its reason for any but 200.
  private func answer(
    to push: Push,
    signedWith token: String,
    through client: HTTPClient
  ) async throws -> (status: Int, reason: String?) {
    var request = HTTPClientRequest(
      url: "\(hosts[push.environment])/3/device/\(push.token)"
    )
    request.method = .POST
    request.headers.add(contentsOf: [
      "authorization": "bearer \(token)",
      "apns-push-type": "alert",
      "apns-topic": push.topic,
      "apns-priority": String(push.priority),
      "apns-expiration": String(push.expires / 1000),
      "apns-collapse-id": push.collapseID,
      "content-type": "application/json",
    ])
    request.body = .bytes(ByteBuffer(bytes: push.payload))
    return try await withThrowingTaskGroup(of: (Int, String?).self) { [request, clock] group in
      group.addTask {
        // The clock decides first, and this only ends a request that ignores being cancelled.
        let response = try await client.execute(request, timeout: .seconds(60))
        let body = try await response.body.collect(upTo: 4_096)
        return (Int(response.status.code), Self.reason(in: Data(body.readableBytesView)))
      }
      group.addTask {
        try await clock.sleep(for: Self.timeout)
        throw Unanswered()
      }
      defer { group.cancelAll() }
      guard let answer = try await group.next() else { throw Unanswered() }
      return answer
    }
  }

  // The reason in an error's body, one of a fixed list of Apple's, or nil for a push that got
  // through and for anything else's answer.
  private static func reason(in body: Data) -> String? {
    struct Refusal: Decodable {
      let reason: String
    }
    do {
      let reason = try JSONDecoder().decode(Refusal.self, from: body).reason
      let isName =
        (1...64).contains(reason.utf8.count)
        && reason.utf8.allSatisfy {
          (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains($0)
            || (UInt8(ascii: "a")...UInt8(ascii: "z")).contains($0)
        }
      return isName ? reason : nil
    } catch {
      return nil
    }
  }

  private static func outcome(_ status: Int, _ reason: String?) -> PushOutcome {
    let failure = PushFailure(status: status, reason: reason)
    return switch (status, reason) {
    case (200, _): .sent
    case (410, _), (400, "BadDeviceToken"), (400, "DeviceTokenNotForTopic"): .unregistered
    case (429, _), (500..., _), (403, "ExpiredProviderToken"): .retry(failure)
    default: .rejected(failure)
    }
  }

  private var seconds: Int { clock.milliseconds / 1000 }

  private func token() throws -> String {
    let now = seconds
    return try state.withLock { state in
      if let token = state.token, now - token.issued < Self.tokenLifetime { return token.value }
      let token = try credentials.token(at: now)
      state.token = (token, now)
      return token
    }
  }

  // Signs the next request with a new token, unless this one is too new to replace, which only a
  // wrong clock explains.
  private func expire(_ token: String) {
    let now = seconds
    state.withLock { state in
      guard let last = state.token, last.value == token, now - last.issued >= Self.tokenMinimum
      else { return }
      state.token = nil
    }
  }

  // Has the next push open new connections, and drops this client's, whose requests under way then
  // try again.
  private func replace(_ client: HTTPClient) async {
    let isCurrent = state.withLock { state in
      guard state.client === client else { return false }
      state.client = Self.makeClient()
      return true
    }
    if isCurrent { await Self.shutDown(client) }
  }

  private static func shutDown(_ client: HTTPClient) async {
    do {
      try await client.shutdown()
    } catch {
      // Its connections are closed all the same.
    }
  }
}
