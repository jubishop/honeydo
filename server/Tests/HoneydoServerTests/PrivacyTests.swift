import AppSync
import Foundation
import HTTPTypes
import HoneydoSync
import HummingbirdTesting
import Testing

// What the server tells each person of the other's private tasks: nothing, in any response.
@Suite(.timeLimit(.minutes(5)))
struct PrivacyTests {
  private static let dishes = uuid("7A000000-0000-4000-8000-000000000001")
  private static let gift = uuid("7A000000-0000-4000-8000-000000000002")
  private static let photo = jpeg
  // The other person's feed says this of a task that turned private, and nothing more.
  private static let removal = #"{"id":"\#(gift.uuidString)","type":"task"}"#

  private struct Phones {
    let mine: Phone
    let theirs: Phone

    init(_ client: any TestClientProtocol, _ person: Person) {
      mine = Phone(client, person)
      theirs = Phone(client, person == .owner ? .second : .owner)
    }

    // A task on my list.
    func add(_ task: UUID, _ title: String, at time: Int, isPrivate: Bool = false) -> SyncRecord {
      mine.write(
        task,
        at: time,
        [
          .title: .string(title), .list: .id(mine.person.id), .markedPrivate: .bool(isPrivate),
          .position: .string("5"),
        ]
      )
    }

    // The answers to every request that the other person's phone can send without changing a task,
    // those about the gift included.
    func answers(after cursor: String) async throws -> [Answer] {
      // Refused, so the answer would hold the server's copy of the gift if it could.
      let refused = theirs.write(gift, at: 9, [.title: .string("")])
      return [
        try await theirs.send(.get, SyncAPI.Path.health),
        try await theirs.send(.get, SyncAPI.Path.people),
        try await theirs.pull(),
        try await theirs.pull(after: cursor),
        try await theirs.pull(after: cursor, isCaughtUp: true),
        try await theirs.push(refused),
        try await theirs.push(refused, after: cursor),
        try await theirs.download(photo),
        try await theirs.upload(photo),
      ]
    }
  }

  @Test(arguments: Person.allCases)
  func aPrivateTaskChangesNoAnswerToTheOtherPerson(person: Person) async throws {
    try await withServer { client in
      let phones = Phones(client, person)
      _ = try await phones.mine.push(phones.add(Self.dishes, "Dishes", at: 1))
      let cursor = try await phones.theirs.pull().decode(PullResponse.self).cursor
      let before = try await phones.answers(after: cursor)
      try #require(before.map(\.status.code) == [200, 200, 200, 200, 304, 200, 200, 404, 204])

      // An open phone waits for a change all the while.
      async let held = phones.theirs.pull(after: cursor, isCaughtUp: true, wait: 1)
      let (mine, gift) = (phones.mine, Self.gift)
      for write in [
        phones.add(gift, "Gift", at: 2, isPrivate: true),
        mine.write(gift, at: 3, [.photo: .string(PhotoAddress.of(Self.photo))]),
        mine.write(gift, at: 4, [.note: .string("Blue"), .due: .string("2026-12-31")]),
        mine.write(gift, at: 5, [.completedAt: .integer(5)]),
        mine.write(gift, at: 6, [.completedAt: .null, .position: .string("7")]),
        mine.write(gift, at: 7, [.deleted: .bool(true)]),
      ] {
        #expect(try await mine.push(write).text == #"{"rejections":[]}"#)
        #expect(try await phones.answers(after: cursor) == before)
      }
      #expect(try await held == before[4])

      // Its person has all of it, on another phone too.
      let other = Phone(client, person)
      let task = try await other.pull().decode(PullResponse.self).changes
        .first { $0.id == gift.uuidString }
      #expect(task?.fields["title"]?.value == .string("Gift"))
      #expect(task?.fields["note"]?.value == .string("Blue"))
      #expect(try await other.download(Self.photo).status == .ok)
    }
  }

  @Test(arguments: Person.allCases)
  func aTaskMadePrivateLeavesOnlyItsRemoval(person: Person) async throws {
    try await withServer { client in
      let phones = Phones(client, person)
      let (mine, theirs, gift) = (phones.mine, phones.theirs, Self.gift)
      _ = try await mine.upload(Self.photo)
      _ = try await mine.push(phones.add(gift, "Gift", at: 1))
      _ = try await mine.push(
        mine.write(gift, at: 2, [.photo: .string(PhotoAddress.of(Self.photo))])
      )
      let shared = try await theirs.pull().decode(PullResponse.self)
      #expect(shared.changes.first?.fields["title"]?.value == .string("Gift"))
      #expect(try await theirs.download(Self.photo).status == .ok)

      _ = try await mine.push(mine.write(gift, at: 3, [.markedPrivate: .bool(true)]))
      let hidden = try await theirs.pull(after: shared.cursor)
      let cursor = try hidden.decode(PullResponse.self).cursor
      let removed =
        #"{"changes":[],"cursor":"\#(cursor)","more":false,"removed":[\#(Self.removal)]}"#
      #expect(hidden.text == removed)
      #expect(try await theirs.pull().text == removed)
      #expect(try await theirs.download(Self.photo).status == .notFound)

      let before = try await phones.answers(after: cursor)
      _ = try await mine.push(mine.write(gift, at: 4, [.title: .string("Blue scarf")]))
      #expect(try await phones.answers(after: cursor) == before)

      // The other person's phone, offline since before, still writes to the task. The write
      // counts, and that phone hears again that the task is gone.
      let late = theirs.write(gift, at: 5, [.note: .string("Is this for me?")])
      #expect(try await theirs.push(late, after: cursor).text == #"{"rejections":[]}"#)
      let again = try await theirs.pull(after: cursor)
      let last = try again.decode(PullResponse.self).cursor
      #expect(
        again.text
          == #"{"changes":[],"cursor":"\#(last)","more":false,"removed":[\#(Self.removal)]}"#
      )

      _ = try await mine.push(mine.write(gift, at: 6, [.markedPrivate: .bool(false)]))
      let back = try await theirs.pull(after: last).decode(PullResponse.self)
      #expect(back.removed.isEmpty)
      #expect(back.changes.map(\.id) == [gift.uuidString])
      #expect(back.changes.first?.fields["title"]?.value == .string("Blue scarf"))
      #expect(back.changes.first?.fields["note"]?.value == .string("Is this for me?"))
      #expect(try await theirs.download(Self.photo).status == .ok)
    }
  }
}
