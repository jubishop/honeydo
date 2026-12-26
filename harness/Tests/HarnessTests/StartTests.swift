import AppSync
import AppSyncHarness
import AppSyncPhone
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

// Tasks that wait in Upcoming until they start, on both people's phones.
@Suite(.timeLimit(.minutes(1)))
struct StartTests {
  @Test func aTaskWaitsOnBothPhonesUntilItStarts() async throws {
    try await withPhones { server, ann, ben, other in
      let tomorrow = Day(minute(24 * 60), in: ann.household.calendar)
      try ann.add("Shelves", to: .second) { $0.start = Due(at: minute(60)) }
      try ann.add("Trip", to: .second) { $0.start = .day(tomorrow) }
      ben.time.set(30 * 60)
      try ben.add("Rake", to: .second)
      #expect(try await server.settle(ann, ben, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.upcoming(.second) == ["Shelves", "Trip"])
        #expect(try phone.open(.second) == ["Rake"])
        phone.time.set(60 * 60)
        #expect(try phone.open(.second) == ["Shelves", "Rake"])
        phone.time.set(48 * 60 * 60)
        #expect(try phone.open(.second) == ["Trip", "Shelves", "Rake"])
        #expect(try phone.upcoming(.second).isEmpty)
      }
    }
  }

  // Ben's phone has the build before start dates, which shows the task on his list and leaves its
  // start alone. The update's migration has the phone reconcile, which brings it.
  @Test func anEarlierBuildSyncsAndGetsTheStartOnceUpdated() async throws {
    try await withPhones { server, ann, ben, _ in
      ben.link.hide([.task: [.start, .notifyWhenStarts]])
      try ann.add("Shelves", to: .second) {
        $0.start = Due(at: minute(60))
        $0.notifyWhenStarts = true
      }
      #expect(await ann.sync() == .synced)
      #expect(await ben.sync() == .synced)
      #expect(try ben.open(.second) == ["Shelves"])
      ben.time.set(10)
      try ben.edit("Shelves") { $0.note = "Level them" }
      #expect(await ben.sync() == .synced)

      ben.link.hide([:])
      try ben.store.edit { edit in try SyncTables.reconcile(in: edit.db) }
      #expect(try await server.settle(ben, ann) == [])
      for phone in [ann, ben] {
        #expect(try phone.upcoming(.second) == ["Shelves"])
        #expect(try phone.task("Shelves").note == "Level them")
        #expect(try phone.task("Shelves").notifyWhenStarts)
      }
    }
  }
}
