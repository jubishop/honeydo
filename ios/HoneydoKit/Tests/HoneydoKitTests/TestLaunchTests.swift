import AppSyncPhone
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

struct TestLaunchTests {
  private let environment = [
    "HONEYDO_FRESH_DATA": "1", "HONEYDO_NOW": "1798228800000", "HONEYDO_SAMPLE_TASKS": "1",
    "HONEYDO_ANIMATIONS": "0",
  ]

  @Test func devReadsTheEnvironment() throws {
    try withTemporaryDirectory { directory in
      let launch = TestLaunch(environment: environment, variant: .dev)
      #expect(!launch.animates)
      let household = try launch.openHousehold(in: directory)
      #expect(household.now == noon)
      #expect(try household.open(.owner) == ["Pick up the cake"])
      #expect(try household.open(.second) == ["Book the dentist"])
      #expect(try household.completed(.second) == ["Return the drill"])
      #expect(try household.task("Pick up the cake").assignedBy == .second)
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
  }
}
