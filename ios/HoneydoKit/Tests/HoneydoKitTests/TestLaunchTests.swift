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
      let household = try launch.openHousehold(in: directory, device: UUID())
      #expect(household.now == noon)
      #expect(try household.open(.owner) == ["Pick up the cake"])
      #expect(try household.open(.second) == ["Book the dentist"])
      #expect(try household.completed(.second) == ["Return the drill"])
      #expect(try household.task("Pick up the cake").assignedBy == .second)
    }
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

  @Test func releaseIgnoresIt() {
    let launch = TestLaunch(environment: environment, variant: .release)
    #expect(launch == TestLaunch(environment: [:], variant: .release))
    #expect(launch.animates)
  }
}
