import AppSync
import FakeAPNs
import Foundation
import HTTPTypes
import HoneydoServer
import HoneydoSync
import HummingbirdTesting
import NIOCore
import Testing

// What the server erases when a phone asks, and what it keeps.
@Suite(.timeLimit(.minutes(5)))
struct ErasingTests {
  enum State: CaseIterable { case open, completed, putBack, deleted, skipped, skippedAndDone }

  // Only what is gone from its list goes, whoever asks. One that was done on one phone though it was skipped on
  // another isn't.
  @Test(arguments: State.allCases)
  func onlyADeletedTaskGoes(state: State) async throws {
    try await withServer { client in
      let (ann, ben) = (Phone(client, .owner), Phone(client, .second))
      let task = UUID()
      try await ann.add(task, "Shelf", at: noon)
      switch state {
      case .open: break
      case .completed: try await ann.complete(task, at: noon + 1)
      case .deleted: try await ann.delete(task, at: noon + 1)
      case .putBack:
        try await ann.delete(task, at: noon + 1)
        try await ann.restore(task, at: noon + 2)
      case .skipped, .skippedAndDone:
        let skip: [FieldName: FieldValue] = [.deleted: .bool(true), .skipped: .bool(true)]
        try await ann.edit(task, at: noon + 1, skip)
        if state == .skippedAndDone { try await ann.complete(task, at: noon) }
      }
      let goes = state == .deleted || state == .skipped
      #expect(try await ben.erase([task]) == [goes ? [] : [task]])
      #expect(try await ann.holds() == (goes ? [] : [task]))
      // The same again finds nothing new.
      #expect(try await ben.erase([task]) == [goes ? [] : [task]])
      // Nothing brings it back.
      _ = try await ann.push(ann.write(task, at: noon + 3, [.note: .string("The oak one")]))
      #expect(try await ann.holds() == (goes ? [] : [task]))
    }
  }

  // A project's tasks that went with it do, but not one that was moved out or came meanwhile, though the phone asks
  // for that too. A task that is there alone isn't deleted.
  @Test func aProjectTakesWhatWentWithIt() async throws {
    try await withServer { client in
      let (ann, trip) = (Phone(client, .owner), UUID())
      let (book, pack, moved, late) = (UUID(), UUID(), UUID(), UUID())
      try await ann.add(trip, "Trip", at: noon, [.isProject: .bool(true)])
      for task in [book, pack, moved] {
        try await ann.add(task, "Task", at: noon, [.project: .id(trip)])
      }
      let along: [FieldName: FieldValue] = [
        .deleted: .bool(true), .deletedTasks: .idSet([book, pack, moved]),
      ]
      try await ann.edit(trip, at: noon + 1, along)
      try await ann.edit(moved, at: noon + 2, [.project: .null])
      try await ann.add(late, "Task", at: noon + 2, [.project: .id(trip)])
      #expect(try await ann.erase([book]) == [[book]])
      let kept = try await ann.erase([trip, book, pack, moved, late])
      #expect(kept.map(Set.init) == [[moved, late]])
      #expect(try await ann.holds() == [moved, late])
    }
  }

  // One that went with it isn't among what the phone asks for, since someone put the project back and deleted it
  // again. Then the project stays whole.
  @Test func aProjectStaysWithATaskThatThePhoneDidNotKnowOf() async throws {
    try await withServer { client in
      let (ann, trip, book, tent) = (Phone(client, .owner), UUID(), UUID(), UUID())
      try await ann.add(trip, "Trip", at: noon, [.isProject: .bool(true)])
      for task in [book, tent] {
        try await ann.add(task, "Task", at: noon, [.project: .id(trip)])
      }
      let along: [FieldName: FieldValue] = [
        .deleted: .bool(true), .deletedTasks: .idSet([book, tent]),
      ]
      try await ann.edit(trip, at: noon + 1, along)
      #expect(try await ann.erase([trip, book]).map(Set.init) == [[trip, book]])
      #expect(try await ann.erase([trip, book, tent]) == [[]])
      #expect(try await ann.holds().isEmpty)
    }
  }

  // Ben finishes a task in Ann's project, which she had deleted and permanently deletes before the server hears of
  // any of it. Nobody hears of that, and neither the sender nor the badges miss what is gone.
  @Test func nobodyHearsOfWhatIsGone() async throws {
    try await NotifiedHousehold.with { household in
      let reports = Reports()
      try await household.session(reports: reports) { run in
        try await run.register()
        let (trip, book, trash) = (UUID(), UUID(), UUID())
        try await run.ann.assign(trip, "Trip", to: .second, at: noon, [.isProject: .bool(true)])
        try await run.ann.assign(
          book,
          "Book",
          to: .second,
          at: noon,
          [.project: .id(trip), .notifyWhenDone: .bool(true)]
        )
        try await run.ann.assign(
          trash,
          "Trash",
          to: .second,
          at: noon,
          [.due: .integer(noon + hour), .notifyWhenDue: .bool(true)]
        )
        try await run.expectSent(["Ben: (1)"])
        let done = run.ben.write(
          book,
          at: noon + 1,
          [.completedAt: .integer(noon + 1), .completedBy: .id(Person.second.id)]
        )
        let gone = [
          run.ben.write(
            trip,
            at: noon + 2,
            [.deleted: .bool(true), .deletedTasks: .idSet([book])]
          ), run.ben.write(trash, at: noon + 2, [.deleted: .bool(true)]),
        ]
        #expect(try await run.ben.erase([trip, book], [trash], after: [done] + gone) == [[], []])
        try await run.expectSent([])
        run.advance(by: 2 * hour)
        try await run.expectSent([])
      }
      #expect(await reports.text.isEmpty)
    }
  }
}

extension Phone {
  // Erases these units of tasks once the server has taken these writes, and returns what it kept of each.
  fileprivate func erase(
    _ units: [UUID]...,
    after writes: [SyncRecord] = []
  ) async throws -> [[UUID]] {
    let request = PushRequest(
      cursor: nil,
      records: writes.map(WireRecord.init),
      erasures: units.map { unit in
        WireErasure(
          records: unit.map { WireKey(type: RecordType.task.rawValue, id: $0.uuidString) }
        )
      }
    )
    let answer = try await send(
      .post,
      SyncAPI.Path.records,
      body: ByteBuffer(bytes: JSONEncoder().encode(request))
    )
    #expect(answer.status == .ok, "\(answer.text)")
    let response = try answer.decode(PushResponse.self)
    #expect(response.rejections.isEmpty)
    return try #require(response.erasures)
      .map { try #require($0).kept.compactMap { UUID(uuidString: $0.id) } }
  }

  // The tasks in the feed of the phone's person.
  fileprivate func holds() async throws -> Set<UUID> {
    let changes = try await pull().decode(PullResponse.self).changes
    return Set(changes.compactMap { UUID(uuidString: $0.id) })
  }
}
