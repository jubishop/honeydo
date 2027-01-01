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
        { try ben.edit("Gift") { $0.checklist = [TaskDraft.Item(text: "Wrap it")] } },
        {
          let gift = try ben.task("Gift")
          try ben.household.setChecked(#require(gift.checklist.first).id, of: gift.id, true)
        },
        { try ben.drag("Gift", before: nil) },
        { try ben.edit("Gift") { $0.due = Due(at: minute(60)) } },
        { try ben.household.sortByDue(.second) },
        { try ben.edit("Gift") { $0.isSomeday = true } },
        { try ben.household.setSomeday(ben.task("Gift").id, false) },
        { try ben.household.setSomeday(ben.task("Gift").id, true) },
        { try ben.complete("Gift") },
        { try ben.delete("Gift") },
        { try ben.restore("Gift") },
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

  // Nor do the turns of one that repeats, or when he did them and what he checked off.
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
            $0.checklist = [TaskDraft.Item(text: "Wrap it")]
          }
        },
        {
          let gift = try ben.task("Gift")
          try ben.household.setChecked(#require(gift.checklist.first).id, of: gift.id, true)
        },
        {
          try ben.complete("Gift")
          #expect(try ben.task("Gift").history(in: .phone).map(\.countLabel) == ["1 of 1"])
        },
        { try ben.household.setCompleted(ben.task("Gift").id, false) },
        { try ben.skip("Gift") },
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
  // Once Ann has moved Ben's task to her list, she can hide it from him, and then from there on his
  // phones hear of nothing.
  @Test func aTaskMovedToOnesOwnListTurnsPrivate() async throws {
    try await withPhones { server, ann, ben, other in
      try ben.add("Rake", to: .second)
      #expect(try await server.settle(ben, ann, other) == [])
      ann.time.set(10)
      try ann.edit("Rake") { $0.list = .owner }
      #expect(try await server.settle(ann, ben, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.open(.owner) == ["Rake"] && phone.open(.second).isEmpty)
        #expect(try phone.task("Rake").assignedBy == nil)
      }

      ann.time.set(20)
      try ann.edit("Rake") { $0.isPrivate = true }
      #expect(try await server.settle(ann, ben, other) == [])
      #expect(try ann.task("Rake").isPrivate)
      for phone in [ben, other] { #expect(try phone.records().isEmpty) }
      let tag = try await server.feedTag(of: ben)
      ann.time.set(30)
      try ann.complete("Rake")
      #expect(try await server.settle(ann, ben, other) == [])
      #expect(try await server.feedTag(of: ben) == tag)

      ann.time.set(40)
      try ann.edit("Rake") { $0.isPrivate = false }
      #expect(try await server.settle(ann, ben, other) == [])
      for phone in [ben, other] { #expect(try phone.completed(.owner) == ["Rake"]) }
    }
  }

  // Ann completes and edits Ben's tasks, and deletes one, while he hides them. What she did reaches his
  // phones, and she learns nothing more of them, whichever phone syncs first.
  @Test(arguments: [false, true])
  func tasksChangedWhileTheirPersonHidesThemStayHidden(isBenFirst: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      for title in ["Gift", "Rake", "Gutters"] { try ben.add(title, to: .second) }
      #expect(try await server.settle(ben, ann, other) == [])
      ben.time.set(10)
      for title in ["Gift", "Rake", "Gutters"] {
        try ben.edit(title) {
          $0.isPrivate = true
          $0.title = "Secret \(title)"
        }
      }
      ann.time.set(20)
      try ann.complete("Gift")
      try ann.edit("Rake") { $0.note = "By the shed" }
      try ann.delete("Gutters")
      let gutters = try #require(try ann.list(of: .second).deleted.first).id
      let order = isBenFirst ? [ben, ann, other] : [ann, ben, other]
      #expect(try await server.settle(order[0], order[1], order[2]) == [])
      #expect(try ann.records().isEmpty)
      for phone in [ben, other] {
        #expect(try phone.completed(.second) == ["Secret Gift"])
        #expect(try phone.task("Secret Gift").completedBy == .owner)
        #expect(try phone.open(.second) == ["Secret Rake"])
        #expect(try phone.task("Secret Rake").note == "By the shed")
        #expect(try phone.deleted(.second) == ["Secret Gutters"])
        #expect(try phone.list(of: .second).deleted.map(\.deletedBy) == [.owner])
      }
      // Hers to put back no longer.
      #expect(throws: Household.Failure.missing) { try ann.household.restore(gutters) }
    }
  }

  // Ben hides his task while Ann, who hasn't heard, moves it to her list. It stays there, and on his
  // phones too, whichever was first and whichever phone syncs first.
  @Test(arguments: [false, true], [false, true])
  func aTaskMovedWhileItsPersonHidesItStaysVisible(isHiddenLast: Bool, isBenFirst: Bool)
    async throws
  {
    try await withPhones { server, ann, ben, other in
      try ben.add("Rake", to: .second)
      #expect(try await server.settle(ben, ann, other) == [])
      ann.time.set(20)
      try ann.edit("Rake") { $0.list = .owner }
      ben.time.set(isHiddenLast ? 30 : 10)
      try ben.edit("Rake") { $0.isPrivate = true }
      let order = isBenFirst ? [ben, ann, other] : [ann, ben, other]
      #expect(try await server.settle(order[0], order[1], order[2]) == [])
      for phone in order {
        #expect(try phone.open(.owner) == ["Rake"] && phone.open(.second).isEmpty)
        #expect(try !phone.task("Rake").isPrivate)
      }
    }
  }

  // The same when Ben had moved the task before, and when Ann hides it too as she takes it. It is hers, and
  // whether he sees it is up to her alone, then and later.
  @Test(arguments: [false, true], [false, true])
  func aTaskThatItsLastPersonHidGoesByItsNewPerson(wasMoved: Bool, annHides: Bool) async throws {
    for (isHiddenLast, isBenFirst) in [(false, false), (false, true), (true, false), (true, true)] {
      try await withPhones { server, ann, ben, other in
        try ben.add("Rake", to: .second)
        if wasMoved {
          for list in [Person.owner, .second] { try ben.edit("Rake") { $0.list = list } }
        }
        #expect(try await server.settle(ben, ann, other) == [])
        ann.time.set(20)
        try ann.edit("Rake") { ($0.list, $0.isPrivate) = (.owner, annHides) }
        ben.time.set(isHiddenLast ? 30 : 10)
        try ben.edit("Rake") { $0.isPrivate = true }
        #expect(
          try await server.settle(isBenFirst ? ben : ann, isBenFirst ? ann : ben, other) == []
        )

        for isPrivate in [annHides, !annHides] {
          if isPrivate != annHides {
            ann.time.set(40)
            try ann.edit("Rake") { $0.isPrivate = isPrivate }
            #expect(try await server.settle(ann, ben, other) == [])
          }
          #expect(try ann.open(.owner) == ["Rake"])
          #expect(try ann.task("Rake").isPrivate == isPrivate)
          #expect(try ann.task("Rake").assignedBy == nil)
          for phone in [ben, other] {
            #expect(try phone.open(.owner) == (isPrivate ? [] : ["Rake"]))
          }
        }
      }
    }
  }

  // Ben's other phone has the build from before each person had a mark of their own. Each of his phones hides
  // his task and shows it for the other, and hiding it on both at once doesn't show it.
  @Test(arguments: [false, true])
  func anOlderBuildHidesAndShowsTasksToo(wasMoved: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      other.link.hide([.task: [.hiddenByOwner, .hiddenBySecond]])
      func sync(_ phones: TestPhone...) async {
        for phone in phones { #expect(await phone.sync() == .synced) }
      }
      try ben.add("Gift", to: .second)
      if wasMoved {
        for list in [Person.owner, .second] { try ben.edit("Gift") { $0.list = list } }
      }
      await sync(ben, ann, other)

      for (index, (first, second)) in [(ben, other), (other, ben)].enumerated() {
        first.time.set(100 * index + 10)
        try first.edit("Gift") { $0.isPrivate = true }
        await sync(first, ann, second)
        #expect(try ann.records().isEmpty)
        #expect(try second.task("Gift").isPrivate)
        second.time.set(100 * index + 20)
        try second.edit("Gift") { $0.isPrivate = false }
        await sync(second, ann, first)
        #expect(try ann.open(.second) == ["Gift"])
        #expect(try !first.task("Gift").isPrivate)
      }

      for (index, phone) in [ben, other].enumerated() {
        phone.time.set(300 + index)
        try phone.edit("Gift") { $0.isPrivate = true }
      }
      for phone in [ben, other, ann] {
        await sync(phone)
        #expect(try await server.feed(of: ann).records.isEmpty)
      }
      await sync(ben)
      for phone in [ben, other] { #expect(try phone.task("Gift").isPrivate) }
    }
  }
}
