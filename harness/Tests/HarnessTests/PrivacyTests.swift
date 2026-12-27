import AppSync
import AppSyncHarness
import AppSyncPhone
import AppSyncServer
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

// What Ann's phone learns of Ben's private tasks.
struct PrivacyTests {
  // Whatever he does with it, her phone hears of nothing, not even that something changed.
  @Test func aPrivateTaskNeverReachesTheOtherPhone() async throws {
    try await withPhones { server, ann, ben, other in
      try ben.add("Rake", to: .second)
      #expect(try await server.settle(ben, ann, other) == [])
      let tag = try await server.feedTag(of: ann)

      let actions: [@Sendable () throws -> Void] = [
        { try ben.add("Gift", to: .second, isPrivate: true) },
        { try ben.edit("Gift") { $0.note = "The blue one" } },
        { try ben.drag("Gift", before: nil) },
        { try ben.edit("Gift") { $0.due = Due(at: minute(60)) } },
        { try ben.household.sortByDue() },
        { try ben.complete("Gift") },
        { try ben.delete("Gift") },
      ]
      for (index, action) in actions.enumerated() {
        ben.time.set(index + 1)
        try action()
        #expect(try await server.settle(ben, ann, other) == [])
        #expect(try ann.records().map { $0.string(.title) } == ["Rake"])
        #expect(try await server.feedTag(of: ann) == tag)
      }
      #expect(try await server.feed(of: ann).removed.isEmpty)
    }
  }

  // Nor do the turns of one that repeats, or when he did them.
  @Test func aPrivateRepeatingTaskNeverReachesTheOtherPhone() async throws {
    try await withPhones { server, ann, ben, other in
      try ben.add("Rake", to: .second)
      #expect(try await server.settle(ben, ann, other) == [])
      let tag = try await server.feedTag(of: ann)

      let actions: [@Sendable () throws -> Void] = [
        {
          try ben.add("Gift", to: .second, due: Due(at: minute(60)), isPrivate: true) {
            $0.repeats = RepeatRule(
              every: 1,
              .schedule(.any, missed: .every),
              zone: "America/Los_Angeles"
            )
          }
        },
        { try ben.complete("Gift") },
        { try ben.household.setCompleted(ben.task("Gift").id, false) },
        { try ben.household.deleteTurn(ben.task("Gift").id) },
        { try ben.edit("Gift") { $0.repeats?.every = 3 } },
        { try ben.complete("Gift") },
        { try ben.delete("Gift") },
      ]
      for (index, action) in actions.enumerated() {
        ben.time.set(index + 1)
        try action()
        #expect(try await server.settle(ben, ann, other) == [])
        #expect(try ann.records().map { $0.string(.title) } == ["Rake"])
        #expect(try await server.feedTag(of: ann) == tag)
      }
      #expect(try await server.feed(of: ann).removed.isEmpty)
    }
  }

  // It disappears from her phone, and comes back in its place with what he changed meanwhile.
  @Test func aTaskTurnsPrivateAndThenVisible() async throws {
    try await withPhones { server, ann, ben, other in
      for (time, title) in ["Rake", "Gift", "Taxes"].enumerated() {
        ben.time.set(time)
        try ben.add(title, to: .second)
      }
      #expect(try await server.settle(ben, ann, other) == [])
      #expect(try ann.open(.second) == ["Taxes", "Gift", "Rake"])

      ben.time.set(10)
      try ben.edit("Gift") { $0.isPrivate = true }
      #expect(try await server.settle(ben, ann, other) == [])
      #expect(try ann.records().map { $0.string(.title) }.sorted() == ["Rake", "Taxes"])
      #expect(try other.open(.second) == ["Taxes", "Gift", "Rake"])

      other.time.set(20)
      try other.edit("Gift") { $0.title = "Blue scarf" }
      #expect(try await server.settle(other, ann, ben) == [])
      ben.time.set(30)
      try ben.edit("Blue scarf") { $0.isPrivate = false }
      #expect(try await server.settle(ben, ann, other) == [])
      #expect(try ann.open(.second) == ["Taxes", "Blue scarf", "Rake"])
    }
  }
}
