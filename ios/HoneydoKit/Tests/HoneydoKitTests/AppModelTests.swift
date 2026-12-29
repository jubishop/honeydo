import AppSyncPhone
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

// What the app shows at the top, against a stand-in for the server.
@MainActor
@Suite(.timeLimit(.minutes(5)))
struct AppModelTests {
  @Test func firstLaunchAsksForTheNamesThenWhoUsesThePhone() async throws {
    try await withApp { app in
      #expect(app.model.phase == .naming(nil))
      #expect(app.server.asked == 0)
      app.model.setActive(true)
      await until { app.model.phase == .choosing(testNames) }
      #expect(testNames.choices.map(\.label) == ["Alex", "Sam"])
      // It can't sync before it knows who uses it.
      #expect(Set(app.server.paths) == ["/v1/people"])

      app.model.choose(testNames.choices[1])
      await until { app.model.phase == .chosen(Viewer(person: .second, names: testNames)) }
      try await app.household.shows(["Dentist"], on: .second)
      #expect(app.reporter.reported.isEmpty)
      #expect(app.people.values == [.second])
    }
  }

  private nonisolated static let tries:
    [(FakeHouseholdServer.Names, AppModel.NamingProblem, SyncProblem?)] = [
      (.failure(.notConnectedToInternet), .offline, nil),
      (.failure(.cannotConnectToHost), .unreachable, nil),
      (.answer(503, ""), .unreachable, nil),
      (
        .answer(401, #"{"error":"Wrong app key.","code":"APP_KEY_INVALID"}"#), .unreachable,
        .refused(status: 401, code: "APP_KEY_INVALID")
      ),
      (.answer(403, "<html>Blocked</html>"), .unreachable, .refused(status: 403, code: nil)),
      (.answer(200, "<html>Sign in</html>"), .unreachable, .unreadable(path: "/v1/people")),
      (.answer(200, #"{"people":[]}"#), .unreachable, .unreadable(path: "/v1/people")),
    ]

  // Without the names, the app says why and goes on trying, and reports a problem once.
  @Test(arguments: tries)
  func aNewPhoneKeepsTryingForTheNames(
    answer: FakeHouseholdServer.Names,
    shown: AppModel.NamingProblem,
    reported: SyncProblem?
  ) async throws {
    try await withApp(FakeHouseholdServer(answer)) { app in
      app.model.setActive(true)
      #expect(await app.namesSleeper.sleeping() == .seconds(5))
      #expect(app.model.phase == .naming(shown))
      app.namesSleeper.wake()
      _ = await app.namesSleeper.sleeping()
      #expect(app.server.asked == 2)
      #expect(app.model.phase == .naming(shown))
      #expect(app.reporter.reported == [reported].compactMap(\.self))

      app.server.set(.told(testNames))
      app.namesSleeper.wake()
      await until { app.model.phase == .choosing(testNames) }
      #expect(app.server.asked == 3)
    }
  }

  // The app needs the server only once. Later it asks once each time it opens until the server
  // answers, and then not again before the next launch.
  @Test func laterLaunchesShowTheLastNamesUntilNewOnesArrive() async throws {
    let offline = FakeHouseholdServer(.failure(.notConnectedToInternet), sync: .offline)
    try await withApp(of: .owner, offline) { app in
      let viewer = Viewer(person: .owner, names: testNames)
      #expect(app.model.phase == .chosen(viewer))
      app.model.setActive(true)
      // Nothing is left to wait for, so it has ended.
      await app.model.asking?.value
      #expect(app.server.asked == 1)
      #expect(app.model.phase == .chosen(viewer))
      await until { app.model.sync.status == .offline }

      let names = PersonNames(owner: "Alexandra", second: "Sam")
      app.server.set(.told(names))
      app.model.setActive(false)
      app.model.setActive(true)
      await until { app.model.phase == .chosen(Viewer(person: .owner, names: names)) }
      app.model.setActive(false)
      app.model.setActive(true)
      #expect(app.model.asking == nil)
      #expect(app.server.asked == 2)

      let again = app.relaunched()
      defer { again.end() }
      #expect(again.model.phase == .chosen(Viewer(person: .owner, names: names)))
      again.model.setActive(true)
      await again.model.asking?.value
      #expect(app.server.asked == 3)
    }
  }

  // Leaving the app drops the request, which says nothing of the server.
  @Test func leavingTheAppStopsAsking() async throws {
    try await withApp(FakeHouseholdServer(.failure(.timedOut))) { app in
      app.model.setActive(true)
      _ = await app.namesSleeper.sleeping()
      let asking = try #require(app.model.asking)
      app.model.enterBackground()
      await asking.value
      #expect(app.server.asked == 1)

      app.server.set(.told(testNames))
      app.model.setActive(true)
      await until { app.model.phase == .choosing(testNames) }
    }
  }

  @Test func aBuildTheServerNoLongerServesNeedsAnUpdate() async throws {
    try await withApp(FakeHouseholdServer(.answer(426, "{}"))) { app in
      app.model.setActive(true)
      await app.model.asking?.value
      #expect(app.model.phase == .updateRequired)
    }
    try await withApp(of: .owner, FakeHouseholdServer(sync: .updateRequired)) { app in
      app.model.setActive(true)
      await until { app.model.phase == .updateRequired }
    }
  }

  // A second tap while the phone changes hands does nothing.
  @Test func settingsChangesWhoUsesThePhone() async throws {
    try await withApp(of: .owner) { app in
      app.model.setActive(true)
      try await app.household.shows(["Dentist"], on: .second)
      try app.household.add("Gift", isPrivate: true)
      app.model.openSettings(for: Viewer(person: .owner, names: testNames))
      let settings = try #require(app.model.settings)
      app.model.openSettings(for: Viewer(person: .owner, names: testNames))
      #expect(app.model.settings === settings)
      #expect(settings.choices.map(\.label) == ["Alex", "Sam"])
      #expect(settings.selection == .owner && !settings.isChanging)

      settings.selection = .second
      #expect(settings.isChanging && settings.selection == .second)
      settings.selection = .owner
      await settings.change?.value
      #expect(settings.selection == .second && !settings.isChanging)
      #expect(settings.failure == nil)
      await until { app.model.phase == .chosen(Viewer(person: .second, names: testNames)) }
      try await app.household.shows(["Dentist"], on: .second)
      #expect(try app.household.open(.owner).isEmpty)
      #expect(app.people.values == [.owner, .second])
    }
  }

  @Test func settingsChangesNothingUntilEverythingHasSynced() async throws {
    try await withApp(of: .owner, FakeHouseholdServer(sync: .offline)) { app in
      try app.household.add("Gift", isPrivate: true)
      app.model.openSettings(for: Viewer(person: .owner, names: testNames))
      let settings = try #require(app.model.settings)
      settings.selection = .second
      await settings.change?.value
      #expect(settings.selection == .owner && !settings.isChanging)
      let failure = try #require(settings.failure)
      #expect(failure.hasPrefix("This phone is still Alex's"))
      #expect(app.model.phase == .chosen(Viewer(person: .owner, names: testNames)))
      #expect(try app.household.open(.owner) == ["Gift"])
    }
  }
}
