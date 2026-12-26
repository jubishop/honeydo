import AppSync
import AppSyncHarness
import AppSyncPhone
import AppSyncServer
import Foundation
import HoneydoSync
import Observation
import Testing

@testable import HoneydoKit

// New phones, and ones that change hands.
@Suite(.timeLimit(.minutes(1)))
struct PhoneTests {
  // Ann deletes the app and installs it again.
  @Test func aReinstallGetsItsPersonsTasksBack() async throws {
    try await withPhones { server, ann, ben, other in
      try ann.add("Taxes", to: .owner)
      try ann.add("Dishes", to: .second)
      ann.time.set(10)
      try ann.add("Gift", to: .owner, isPrivate: true)
      ann.time.set(20)
      try ann.add("Rake", to: .owner)
      try ann.complete("Rake")
      try ben.add("Secret", to: .second, isPrivate: true)
      #expect(try await server.settle(ann, ben, other) == [])

      let new = try TestPhone(of: nil)
      defer { new.remove() }
      new.link.connect(ann.link.client)
      // It asks for no tasks until she says who she is.
      #expect(await new.sync() == .noMember)
      #expect(new.link.made.isEmpty)
      try new.household.choose(.owner)
      #expect(try await server.settle(new, ben, other) == [])
      #expect(try new.open(.owner) == ["Gift", "Taxes"])
      #expect(try new.completed(.owner) == ["Rake"])
      #expect(try new.open(.second) == ["Dishes"])
      #expect(try new.records() == ann.records())
      #expect(try new.id() != ann.id())
    }
  }

  // Someone picked Ann on Ben's new phone, and made edits there before noticing. The change sends
  // them first, then leaves nothing on the phone but what Ben may see.
  @Test func aPhoneThatChangesHandsKeepsNothingOfTheFirstPersons() async throws {
    try await withPhones { server, ann, ben, _ in
      try ann.add("Gift", to: .owner, isPrivate: true)
      try ann.add("Dishes", to: .second)
      try ben.add("Secret", to: .second, isPrivate: true)
      #expect(try await server.settle(ann, ben) == [])
      let phone = try TestPhone(of: .owner)
      defer { phone.remove() }
      phone.link.connect(ann.link.client)
      #expect(await phone.sync() == .synced)
      #expect(try phone.open(.owner) == ["Gift"])
      let id = try phone.id()
      phone.time.set(10)
      try phone.edit("Gift") { $0.title = "Blue scarf" }

      // Offline it can't send them, so it stays Ann's.
      phone.link.goOffline()
      #expect(await phone.change(to: .second) == false)
      #expect(try phone.open(.owner) == ["Blue scarf"])

      phone.link.reconnect()
      #expect(await phone.change(to: .second))
      #expect(try phone.records().isEmpty)
      #expect(try await server.settle(phone, ann, ben) == [])
      #expect(try phone.open(.second) == ben.open(.second))
      #expect(Set(try phone.open(.second)) == ["Dishes", "Secret"])
      #expect(try phone.open(.owner).isEmpty)
      #expect(try ann.open(.owner) == ["Blue scarf"])
      #expect(try phone.id() == id)
    }
  }

  // The edit has yet to reach the server, which would otherwise take it for the other person's.
  @Test func anEditDuringTheChangeStopsIt() async throws {
    try await withPhones { server, ann, ben, other throws in
      await #expect(throws: PhoneStore.Failure.unsynced) {
        try await ann.engine.change(to: Person.second.id) {
          try ann.add("Gift", to: .owner, isPrivate: true)
        }
      }
      #expect(try ann.store.member() == Person.owner.id)
      #expect(try await server.settle(ann, ben, other) == [])
      #expect(try ann.open(.owner) == ["Gift"])
      #expect(try ben.records().isEmpty)
    }
  }

  // The names come from the server's own settings. Offline, the app says so until they do.
  @MainActor
  @Test func aNewPhoneGetsTheNamesThenItsPersonsTasks() async throws {
    let clock = SharedClock()
    try await withNewPhone(clock) { phone, app throws in
      phone.link.goOffline()
      app.setActive(true)
      await clock.sleeping(for: AppModel.namesRetry, by: 1)
      #expect(app.phase == .naming(.offline))
      phone.link.reconnect()
      clock.advance(by: AppModel.namesRetry)
      await until { app.phase == .choosing(names) }

      app.choose(names.choices[1])
      await until { app.phase == .chosen(Viewer(person: .second, names: names)) }
      let list = ListModel(
        household: phone.household,
        viewer: Viewer(person: .second, names: names)
      )
      list.start()
      await until { list.list?.open.map(\.title) == ["Dishes"] }
      #expect(try list.assigner(of: phone.task("Dishes")) == "Ann")
    }
  }

  // The server refuses an old build before anyone has said who uses the phone.
  @MainActor
  @Test func anOldBuildNeedsAnUpdateAtFirstLaunch() async throws {
    try await withNewPhone(SharedClock(), minimumBuild: 11) { _, app in
      app.setActive(true)
      await until { app.phase == .updateRequired }
    }
  }

  // Runs `body` with the open app on a phone that nobody has set up, once Ann has assigned Ben the
  // dishes from hers. Only `clock` moves the time that the phone and the server wait by.
  @MainActor
  private func withNewPhone(
    _ clock: SharedClock,
    minimumBuild: Int? = nil,
    _ body: @MainActor (TestPhone, AppModel) async throws -> Void
  ) async throws {
    let server = try testServer()
    let ann = try TestPhone(of: .owner)
    let phone = try TestPhone(of: nil, now: { clock.instant })
    defer {
      server.remove()
      ann.remove()
      phone.remove()
    }
    try ann.add("Dishes", to: .second)
    try await server.session([ann]) { #expect(await ann.sync() == .synced) }
    try await server.session([phone], minimumBuild: minimumBuild, clock: clock) { @MainActor in
      let app = AppModel(
        household: phone.household,
        engine: phone.engine,
        sync: SyncModel(
          store: phone.store,
          engine: phone.engine,
          sleeper: clock,
          photoSleeper: clock,
          network: SteadyNetwork()
        ),
        namesRequest: NamesRequest(server: phone.server, transport: phone.link),
        reporter: phone.reporter,
        sleeper: clock
      )
      defer {
        app.setActive(false)
        app.sync.stop()
      }
      try await body(phone, app)
      #expect(phone.reporter.reported.isEmpty)
    }
  }
}

extension TestPhone {
  // Has Settings make the phone someone else's, and returns whether it did.
  @MainActor
  fileprivate func change(to person: Person) async -> Bool {
    let settings = SettingsModel(viewer: Viewer(person: .owner, names: names), engine: engine)
    settings.selection = person
    await settings.change?.value
    #expect((settings.failure == nil) == (settings.selection == person))
    return settings.selection == person
  }
}

private struct SteadyNetwork: NetworkMonitor {
  func paths() -> AsyncStream<Bool> {
    AsyncStream { $0.yield(true) }
  }
}

// Waits until `condition`, which reads a model, holds, or the test is cancelled.
@MainActor
private func until(_ condition: @escaping @MainActor () -> Bool) async {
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
