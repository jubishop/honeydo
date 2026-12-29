import AppSync
import AppSyncPhone
import Foundation
import HoneydoSync

// An in-process stand-in for the server, which Honeydo Dev uses in place of the network when a UI
// test asks for one.
enum FakeServer: String, Sendable, CaseIterable {
  // Tells the two people's names, Alex and Sam, accepts every edit, and holds no other phone's tasks.
  case accepting
  // The same, but holds the tasks in `SampleTasks` and their photo, as if Sam's phone had sent them.
  case sampleTasks = "sample-tasks"
  // The same, but holds the projects in `SampleProjects`.
  case sampleProjects = "sample-projects"
  // The same, but holds the tasks in `ShowcaseTasks` and their photo.
  case showcase
  // The phone has no network connection.
  case offline
  // The server no longer serves this build.
  case updateRequired = "update-required"

  // The transport to it, whose sample tasks are recent at `now`, in milliseconds since the Unix epoch.
  func transport(at now: Int) -> any HTTPTransport {
    switch self {
    case .accepting: NamingTransport(sync: FakeServerTransport(.accepting))
    case .sampleTasks:
      NamingTransport(
        sync: FakeServerTransport(.accepting, holding: SampleTasks.records(at: now)),
        photo: SamplePicture.ofTask
      )
    case .sampleProjects:
      NamingTransport(
        sync: FakeServerTransport(.accepting, holding: SampleProjects.records(at: now))
      )
    case .showcase:
      NamingTransport(
        sync: FakeServerTransport(.accepting, holding: ShowcaseTasks.records(at: now)),
        photo: SamplePicture.ofPaint
      )
    case .offline: FakeServerTransport(.offline)
    case .updateRequired: FakeServerTransport(.updateRequired)
    }
  }
}

// Answers Honeydo's own requests itself, and those for the photo it holds, if any, and leaves the rest
// to sync's own stand-in.
private struct NamingTransport: HTTPTransport {
  let sync: FakeServerTransport
  var photo: Data?

  func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    guard let url = request.url else { throw URLError(.badURL) }
    if url.path().hasPrefix(SyncAPI.Path.devices) { return (Data(), try Self.response(204, url)) }
    if let photo, request.httpMethod == "GET",
      url.path() == SyncAPI.Path.photo(PhotoAddress.of(photo))
    {
      return (photo, try Self.response(200, url, type: "image/jpeg"))
    }
    guard url.path() == SyncAPI.Path.people else { return try await sync.send(request) }
    let people = PeopleResponse(people: [
      .init(id: Person.owner.id, name: "Alex"), .init(id: Person.second.id, name: "Sam"),
    ])
    return (try JSONEncoder().encode(people), try Self.response(200, url))
  }

  private static func response(
    _ status: Int,
    _ url: URL,
    type: String = "application/json"
  ) throws -> HTTPURLResponse {
    guard
      let response = HTTPURLResponse(
        url: url,
        statusCode: status,
        httpVersion: "HTTP/1.1",
        headerFields: ["Content-Type": type]
      )
    else { throw URLError(.badServerResponse) }
    return response
  }
}

// Made-up tasks by the second person: one assigned to the owner, and an open one, one that the owner
// completed, and one that starts in three days, with a checklist, on their own list. That one repeated
// before, and was done five days ago, and left unfinished eight days ago. The first two have the same photo.
enum SampleTasks {
  // The completed one's. Nobody can ever own a domain under `.example`.
  private static let noteWithLinks =
    "https://toolshed.example/drills\ndesk@toolshed.example\nBefore noon"

  static func records(at now: Int) -> [SyncRecord] {
    let hour = 3_600_000
    let photo = FieldValue.string(PhotoAddress.of(SamplePicture.ofTask))
    let tasks: [(Person, [FieldName: FieldValue])] = [
      (
        .owner,
        [
          .title: .string("Pick up the cake"), .assignedBy: .id(Person.second.id),
          .note: .string("Ask for candles"), .due: .integer(now + 24 * hour),
          .notifyWhenDue: .bool(true), .photo: photo,
        ]
      ),
      (
        .second,
        [
          .title: .string("Book the dentist"), .note: .string("Any morning works"), .photo: photo,
        ]
      ),
      (
        .second,
        [
          .title: .string("Return the drill"), .note: .string(noteWithLinks),
          .completedAt: .integer(now - hour), .completedBy: .id(Person.owner.id),
        ]
      ),
      (
        .second,
        [
          .title: .string("Plan the garden"), .start: .integer(now + 72 * hour),
          .checklist: checklist(at: now - 2 * hour),
          .history: history(at: now - 5 * 24 * hour).times.value,
          .itemHistory: history(at: now - 5 * 24 * hour).items.value,
        ]
      ),
    ]
    return tasks.enumerated()
      .map { index, task in
        let clock = SyncClock(time: now - 2 * hour, counter: index, phone: id(0))
        let values = task.1.merging([
          .list: .id(task.0.id), .position: .string("\(clock.time)50000\(index + 1)"),
        ]) { $1 }
        return SyncRecord(
          type: .task,
          id: id(UInt8(index + 1)),
          fields: values.mapValues { SyncField($0, clock: clock) }
        )
      }
  }

  // Of two items, the first of them checked off.
  private static func checklist(at time: Int) -> FieldValue {
    let clock = SyncClock(time: time, counter: 0, phone: id(0))
    let items = [("Measure the beds", true), ("Order seeds", false)].enumerated()
      .map { index, item in
        let fields: [FieldName: FieldValue] = [
          .text: .string(item.0), .done: .bool(item.1), .position: .string("\(index + 1)"),
        ]
        let held = SyncItem.held(fields.mapValues { SyncField($0, clock: clock) })
        return (id(UInt8(index + 10)), held)
      }
    return .items(Dictionary(uniqueKeysWithValues: items))
  }

  // Of a turn done at a time, and of one three days before it that nobody finished.
  private static func history(at time: Int) -> (times: History, items: ItemHistory) {
    var (times, items) = (History(), ItemHistory())
    times.add(time, undo: History.Undo(turn: Turn()))
    let missed = Date(milliseconds: time - 3 * 86_400_000)
    items.add(
      .missed(Day(missed, in: .phone)),
      [.init(text: "Measure the beds", isChecked: false), .init(text: "Weed", isChecked: true)]
    )
    items.add(
      .done(time),
      [
        .init(text: "Measure the beds", isChecked: true), .init(text: "Weed", isChecked: true),
        .init(text: "Order seeds", isChecked: false),
      ]
    )
    return (times, items)
  }

  private static func id(_ number: UInt8) -> UUID {
    UUID(uuid: (0x5A, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, number))
  }
}
