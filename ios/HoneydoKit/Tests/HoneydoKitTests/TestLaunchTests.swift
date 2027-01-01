import AppSync
import AppSyncPhone
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

struct TestLaunchTests {
  private let environment = [
    "HONEYDO_FRESH_DATA": "1", "HONEYDO_NOW": "1798228800000", "HONEYDO_ANIMATIONS": "0",
    "HONEYDO_FAKE_SERVER": "sample-tasks", "HONEYDO_NOTIFICATIONS": "denied",
    "HONEYDO_NOTIFICATION_TAP": "5A000000-0000-4000-8000-000000000001", "HONEYDO_LOCKED": "1",
  ]

  @MainActor
  @Test func devReadsTheEnvironment() async throws {
    let launch = TestLaunch(environment: environment, variant: .dev)
    let notifications = try #require(launch.notificationSystem)
    #expect(await notifications.permission() == .denied)
    #expect(launch.tapped == SampleTasks.records(at: 0).first?.id)
    #expect(launch.feedback(nil) is FakeFeedbackSender)
    try withTemporaryDirectory { directory in
      let launch = TestLaunch(environment: environment, variant: .dev)
      #expect(!launch.animates)
      #expect(launch.isLocked)
      let household = try launch.openHousehold(in: directory, device: UUID())
      #expect(household.now == noon)
      #expect(!(launch.transport is URLSessionTransport))
      #expect(launch.samplePicture != nil)
    }
  }

  @Test(arguments: FakeServer.allCases.filter { $0 != .showcase })
  func aFakeServerAnswersAsItsNameSays(server: FakeServer) async throws {
    let launch = TestLaunch(environment: ["HONEYDO_FAKE_SERVER": server.rawValue], variant: .dev)
    let household = try syncingHousehold(of: .owner)
    let engine = SyncEngine(
      store: household.store,
      server: testServer,
      transport: launch.transport,
      reporter: RecordingReporter()
    )
    let outcome = await engine.sync()
    let photo = await engine.movePhoto(.download)
    let names: PersonNames?
    do throws(ServerRequest.Failure) {
      names = try await ServerRequest(server: testServer, transport: launch.transport).names()
    } catch {
      #expect(error == (server == .offline ? .offline : .updateRequired))
      names = nil
    }
    switch server {
    case .accepting, .sampleTasks, .sampleProjects, .showcase:
      #expect(outcome == .synced)
      #expect(names == testNames)
    case .offline: #expect(outcome == .offline && names == nil)
    case .updateRequired:
      #expect(outcome == .updateRequired(minimumBuild: 1_000_000) && names == nil)
    }
    let holdsSamples = server == .sampleTasks
    let holdsProjects = server == .sampleProjects
    let cabin = holdsProjects ? ["Open the cabin"] : []
    #expect(try household.open(.owner) == (holdsSamples ? ["Pick up the cake"] : cabin))
    let trip = holdsProjects ? ["Beach trip"] : []
    #expect(try household.open(.second) == (holdsSamples ? ["Book the dentist"] : trip))
    #expect(try household.upcoming(.second) == (holdsSamples ? ["Plan the garden"] : []))
    #expect(try household.completed(.second) == (holdsSamples ? ["Return the drill"] : []))
    #expect((photo == .moved) == holdsSamples)
    let photos = try (household.list(.owner).open + household.list(.second).open)
      .compactMap(\.photo)
    #expect(photos.count == (holdsSamples ? 2 : 0))
  }

  // Everything the screenshots show is there, as of any time.
  @Test func theShowcaseFillsEveryGroup() async throws {
    let household = try syncingHousehold(of: .owner)
    let launch = TestLaunch(
      environment: [
        "HONEYDO_FAKE_SERVER": "showcase",
        "HONEYDO_NOW": String(household.now.milliseconds),
      ],
      variant: .dev
    )
    let engine = SyncEngine(
      store: household.store,
      server: testServer,
      transport: launch.transport,
      reporter: RecordingReporter()
    )
    #expect(await engine.sync() == .synced)
    #expect(await engine.movePhoto(.download) == .moved)
    #expect(
      try household.open(.owner) == [
        "Buy paint for the hall", "Weekend at the cabin", "Clean the kitchen",
        "Return the library books", "Take out the recycling", "Book the car service",
        "Order Sam's birthday present", "Fix the squeaky door",
      ]
    )
    #expect(
      try household.upcoming(.owner) == ["Cover the patio furniture", "Renew the passports"]
    )
    #expect(
      try household.completed(.owner) == [
        "Replace the smoke alarm battery", "Hang the new shelves", "Clean the kitchen",
      ]
    )
    let (own, others) = (try household.list(.owner), try household.list(.second))
    #expect(
      own.someday.map(\.title) == [
        "Build a treehouse", "Sort the old photos", "Learn to make sourdough",
      ]
    )
    #expect(own.someday.compactMap(\.checklistLabel) == ["2 of 5"])
    #expect(own.deleted.map(\.title) == ["Sell the old bikes"])
    #expect(own.open.filter { $0.photo != nil }.map(\.title) == ["Buy paint for the hall"])
    #expect(own.open.filter(\.isPrivate).map(\.title) == ["Order Sam's birthday present"])
    #expect(own.open.filter(\.isProject).map(\.tasksLabel) == ["2 of 6"])
    #expect(own.open.compactMap(\.checklistLabel) == ["1 of 3", "1 of 3"])
    let kitchen = try #require(own.open.first { $0.title == "Clean the kitchen" })
    #expect(
      kitchen.history(in: household.calendar).map(\.countLabel) == [
        "3 of 3", "2 of 3", "1 of 3", "3 of 3", "3 of 3",
      ]
    )
    #expect(others.open.count == 7)
    #expect(others.open.filter { $0.assignedBy == .owner }.count == 2)
    #expect(others.completed.map(\.title) == ["Order the cat food"])
  }

  @Test func freshDataEmptiesTheDatabase() throws {
    try withTemporaryDirectory { directory in
      let device = UUID()
      let kept = TestLaunch(environment: [:], variant: .dev)
      #expect(kept.animates)
      let first = try kept.openHousehold(in: directory, device: device)
      try first.choose(.owner)
      try first.add("Dishes")
      let reopened = try kept.openHousehold(in: directory, device: device)
      #expect(try reopened.open(.owner) == ["Dishes"])
      let fresh = TestLaunch(environment: ["HONEYDO_FRESH_DATA": "1"], variant: .dev)
      let emptied = try fresh.openHousehold(in: directory, device: device)
      #expect(try emptied.store.read(Household.person) == nil)
      #expect(try emptied.open(.owner).isEmpty)
    }
  }

  // iPhone backups and phone-to-phone transfers copy the database, and with it the phone's ID.
  @Test func aPhoneSetUpFromAnothersBackupGetsAnIDOfItsOwn() throws {
    try withTemporaryDirectory { directory in
      let launch = TestLaunch(environment: [:], variant: .release)
      func open(on device: UUID) throws -> (household: Household, phoneID: UUID?) {
        let household = try launch.openHousehold(in: directory, device: device)
        return (household, try household.store.read { db in try SyncState.fetch(db)?.phoneID })
      }
      let (device, other) = (UUID(), UUID())
      let first = try open(on: device).household
      try first.choose(.owner)
      try first.add("Dishes")
      let phone = try #require(try open(on: device).phoneID)
      #expect(try open(on: device).phoneID == phone)

      let copy = try open(on: other)
      let copyID = try #require(copy.phoneID)
      #expect(copyID != phone)
      #expect(try copy.household.store.read(Household.person) == .owner)
      #expect(try copy.household.open(.owner) == ["Dishes"])
      #expect(try open(on: other).phoneID == copyID)
    }
  }

  @MainActor
  @Test func releaseIgnoresIt() {
    let launch = TestLaunch(environment: environment, variant: .release)
    #expect(launch == TestLaunch(environment: [:], variant: .release))
    #expect(launch.animates)
    #expect(!launch.isLocked)
    #expect(launch.transport is URLSessionTransport)
    #expect(launch.notificationSystem == nil)
    #expect(launch.tapped == nil)
    #expect(launch.samplePicture == nil)
    #expect(launch.feedback(nil) == nil)
  }
}
