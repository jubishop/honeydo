import AppSync
import AppSyncServer
import Foundation
import HTTPTypes
import HoneydoServer
import HoneydoSync
import Hummingbird
import HummingbirdTesting
import NIOCore
import Testing

let names = ["HONEYDO_OWNER_NAME": "Ann", "HONEYDO_SECOND_PERSON_NAME": "Ben"]

func uuid(_ text: String) -> UUID {
  guard let id = UUID(uuidString: text) else { fatalError("\(text) is not a UUID") }
  return id
}

func header(_ name: String) -> HTTPField.Name {
  guard let field = HTTPField.Name(name) else { fatalError("\(name) is not a header name") }
  return field
}

// Runs `body` against a new server in process, on a temporary directory of its own.
func withServer(
  _ body: @Sendable (any TestClientProtocol) async throws -> Void
) async throws {
  let server = try HoneydoServer(ServerSettings(prefix: "HONEYDO", environment: names))
  try await withServerDirectory { directory in
    try await buildApplication(server, configuration(in: directory)).test(.router, body)
  }
}

// Runs `body` with a directory for a server's files, which it removes afterward.
func withServerDirectory(_ body: (URL) async throws -> Void) async throws {
  let directory = FileManager.default.temporaryDirectory
    .appending(path: "honeydo-server-tests-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer {
    do {
      try FileManager.default.removeItem(at: directory)
    } catch {
      Issue.record("Couldn't remove \(directory.path): \(error)")
    }
  }
  try await body(directory)
}

func configuration(
  in directory: URL,
  clock: any ServerClock = SystemClock()
) -> ServerConfiguration {
  ServerConfiguration(
    databasePath: directory.appending(path: "honeydo.sqlite").path,
    photosDirectory: directory.appending(path: "photos").path,
    appKey: Phone.appKey,
    clock: clock
  )
}

// Someone's phone, as the requests it sends.
struct Phone: Sendable {
  static let appKey = "test-app-key"

  let client: any TestClientProtocol
  let person: Person
  // This install's own ID, which its clocks carry.
  let id: UUID
  // What every request but the health check needs, and a fixed request ID, so that two answers
  // alike in all else are equal.
  var headers: HTTPFields

  init(_ client: any TestClientProtocol, _ person: Person, id: UUID = UUID()) {
    self.client = client
    self.person = person
    self.id = id
    headers = [
      header(honeydo.headers.appKey): Self.appKey,
      header(honeydo.headers.client): "ios/1.0.0/1",
      header(honeydo.headers.member): person.id.uuidString,
      header(honeydo.headers.requestID): "test",
    ]
  }

  // One write to a task, whose fields share a clock.
  func write(_ task: UUID, at time: Int, _ values: [FieldName: FieldValue]) -> SyncRecord {
    let clock = SyncClock(time: time, counter: 0, phone: id)
    return SyncRecord(
      type: .task,
      id: task,
      fields: values.mapValues { SyncField($0, clock: clock) }
    )
  }

  func push(_ writes: SyncRecord..., after cursor: String? = nil) async throws -> Answer {
    let request = PushRequest(cursor: cursor, records: writes.map(WireRecord.init))
    return try await send(
      .post,
      SyncAPI.Path.records,
      body: ByteBuffer(bytes: JSONEncoder().encode(request))
    )
  }

  // Pulls what follows a cursor, or everything. A caught-up phone sends its cursor as the ETag it
  // was given, and can have the server hold the answer for some seconds.
  func pull(
    after cursor: String? = nil,
    isCaughtUp: Bool = false,
    wait: Int = 0
  ) async throws -> Answer {
    var headers = HTTPFields()
    if let cursor, isCaughtUp { headers[.ifNoneMatch] = "\"\(cursor)\"" }
    let after = cursor.map { "&\(SyncAPI.Path.after)=\($0)" } ?? ""
    return try await send(
      .get,
      "\(SyncAPI.Path.changes)?\(SyncAPI.Path.wait)=\(wait)\(after)",
      headers: headers
    )
  }

  func upload(_ photo: [UInt8]) async throws -> Answer {
    try await send(
      .put,
      SyncAPI.Path.photo(PhotoAddress.of(photo)),
      body: ByteBuffer(bytes: photo)
    )
  }

  func download(_ photo: [UInt8]) async throws -> Answer {
    try await send(.get, SyncAPI.Path.photo(PhotoAddress.of(photo)))
  }

  func send(
    _ method: HTTPRequest.Method,
    _ uri: String,
    body: ByteBuffer? = nil,
    headers extra: HTTPFields = [:]
  ) async throws -> Answer {
    var headers = headers
    headers.append(contentsOf: extra)
    return Answer(
      try await client.execute(uri: uri, method: method, headers: headers, body: body)
    )
  }
}

// Everything a response tells the phone.
struct Answer: Equatable {
  let status: HTTPResponse.Status
  let headers: HTTPFields
  let body: ByteBuffer

  init(_ response: TestResponse) {
    status = response.status
    headers = response.headers
    body = response.body
  }

  var text: String { String(buffer: body) }

  func decode<Value: Decodable>(_ type: Value.Type) throws -> Value {
    try JSONDecoder().decode(type, from: Data(body.readableBytesView))
  }
}

// A JPEG up to its frame header, which is all the server reads.
let jpeg: [UInt8] = [
  0xFF, 0xD8, 0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x00, 0x64, 0x00, 0xC8, 0x01, 0x01, 0x11, 0x00, 0xFF,
  0xD9,
]
