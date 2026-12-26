import AppSyncPhone
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

struct TestLaunchTests {
  private let environment = [
    "HONEYDO_FRESH_DATA": "1", "HONEYDO_NOW": "1798228800000", "HONEYDO_ANIMATIONS": "0",
    "HONEYDO_FAKE_SERVER": "sample-tasks",
  ]

  @Test func devReadsTheEnvironment() throws {
    try withTemporaryDirectory { directory in
      let launch = TestLaunch(environment: environment, variant: .dev)
      #expect(!launch.animates)
      let household = try launch.openHousehold(in: directory)
      #expect(household.now == noon)
      #expect(!(launch.transport is URLSessionTransport))
    }
  }

  @Test(arguments: FakeServer.allCases)
  func aFakeServerAnswersAsItsNameSays(server: FakeServer) async throws {
    let launch = TestLaunch(environment: ["HONEYDO_FAKE_SERVER": server.rawValue], variant: .dev)
    try await withAsyncHousehold { household throws in
      let engine = SyncEngine(
        store: household.store,
        server: testServer,
        transport: launch.transport,
        reporter: RecordingReporter()
      )
      let outcome = await engine.sync()
      let names: PersonNames?
      do throws(NamesRequest.Failure) {
        names = try await NamesRequest(server: testServer, transport: launch.transport).send()
      } catch {
        #expect(error == (server == .offline ? .offline : .updateRequired))
        names = nil
      }
      switch server {
      case .accepting, .sampleTasks:
        #expect(outcome == .synced)
        #expect(names == testNames)
      case .offline: #expect(outcome == .offline && names == nil)
      case .updateRequired:
        #expect(outcome == .updateRequired(minimumBuild: 1_000_000) && names == nil)
      }
      let holdsSamples = server == .sampleTasks
      #expect(try household.open(.owner) == (holdsSamples ? ["Pick up the cake"] : []))
      #expect(try household.open(.second) == (holdsSamples ? ["Book the dentist"] : []))
      #expect(try household.completed(.second) == (holdsSamples ? ["Return the drill"] : []))
    }
  }

  @Test func freshDataEmptiesTheDatabase() throws {
    try withTemporaryDirectory { directory in
      let kept = TestLaunch(environment: [:], variant: .dev)
      #expect(kept.animates)
      let first = try kept.openHousehold(in: directory)
      try first.choose(.owner)
      try first.add("Dishes")
      #expect(try kept.openHousehold(in: directory).open(.owner) == ["Dishes"])
      let fresh = TestLaunch(environment: ["HONEYDO_FRESH_DATA": "1"], variant: .dev)
      let emptied = try fresh.openHousehold(in: directory)
      #expect(try emptied.store.read(Household.person) == nil)
      #expect(try emptied.open(.owner).isEmpty)
    }
  }

  @Test func releaseIgnoresIt() {
    let launch = TestLaunch(environment: environment, variant: .release)
    #expect(launch == TestLaunch(environment: [:], variant: .release))
    #expect(launch.animates)
    #expect(launch.transport is URLSessionTransport)
  }
}
