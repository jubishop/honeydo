import AppSync
import AppSyncHarness
import AppSyncPhone
import AppSyncServer
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

// Each row of the design's merge outcomes, but what they say of notifications, and more edits at
// once. The phones act before any of them syncs again, then sync in either order, and all three show
// the same outcome.
struct RaceTests {
  // Ann and Ben each have a phone, and Ben another.
  enum Phone { case ann, ben, bensOther }

  struct Action: Sendable {
    let phone: Phone
    // Seconds after the phones' start.
    let time: Int
    // What the person does, on the phone and to the dishes, by their ID.
    let act: @Sendable (TestPhone, UUID) throws -> Void

    static func ann(
      at time: Int,
      _ act: @escaping @Sendable (TestPhone, UUID) throws -> Void
    ) -> Action { Action(phone: .ann, time: time, act: act) }

    static func ben(
      at time: Int,
      _ act: @escaping @Sendable (TestPhone, UUID) throws -> Void
    ) -> Action { Action(phone: .ben, time: time, act: act) }

    static func bensOther(
      at time: Int,
      _ act: @escaping @Sendable (TestPhone, UUID) throws -> Void
    ) -> Action { Action(phone: .bensOther, time: time, act: act) }
  }

  // Ben's list starts with a gift of his own on top, then the dishes, which Ann assigned him and are
  // due in an hour, then his taxes, due in half an hour.
  struct Race: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let actions: [Action]
    var anns: [String] = []
    var annsCompleted: [String] = []
    var bens = ["Gift", "Taxes"]
    var bensUpcoming: [String] = []
    var bensCompleted: [String] = []
    // What of either's can be put back, the latest deleted first.
    var annsDeleted: [String] = []
    var bensDeleted: [String] = []
    // What some of the dishes' fields come to.
    var dishes: [FieldName: FieldValue] = [:]
  }

  private static let races: [Race] = [
    Race(
      testDescription: "Completed while its assigner edits it",
      actions: [
        .ben(at: 10) { ben, _ in try ben.complete("Dishes") },
        .ann(at: 20) { ann, _ in try ann.edit("Dishes") { $0.title = "Dishes and pans" } },
      ],
      bensCompleted: ["Dishes and pans"]
    ),
    Race(
      testDescription: "Completed while its assigner deletes it",
      actions: [
        .ben(at: 20) { ben, _ in try ben.complete("Dishes") },
        .ann(at: 10) { ann, _ in try ann.delete("Dishes") },
      ],
      bensDeleted: ["Dishes"],
      dishes: [.deletedBy: .id(Person.owner.id)]
    ),
    Race(
      testDescription: "Deleted while its assigner edits it",
      actions: [
        .ben(at: 10) { ben, _ in try ben.delete("Dishes") },
        .ann(at: 20) { ann, _ in try ann.edit("Dishes") { $0.title = "Dishes and pans" } },
      ],
      bensDeleted: ["Dishes and pans"]
    ),
    Race(
      testDescription: "Deleted and put back while its assigner edits it",
      actions: [
        .ben(at: 10) { ben, _ in try ben.delete("Dishes") },
        .ann(at: 20) { ann, _ in try ann.edit("Dishes") { $0.title = "Dishes and pans" } },
        .ben(at: 30) { ben, _ in try ben.restore("Dishes") },
      ],
      bens: ["Gift", "Dishes and pans", "Taxes"]
    ),
    Race(
      testDescription: "Deleted by both people, last by its assigner",
      actions: [
        .ben(at: 10) { ben, _ in try ben.delete("Dishes") },
        .ann(at: 20) { ann, _ in try ann.delete("Dishes") },
      ],
      bensDeleted: ["Dishes"],
      dishes: [.deletedBy: .id(Person.owner.id)]
    ),
    Race(
      testDescription: "Deleted by both people, last by the one whose list it is on",
      actions: [
        .ann(at: 10) { ann, _ in try ann.delete("Dishes") },
        .ben(at: 20) { ben, _ in try ben.delete("Dishes") },
      ],
      bensDeleted: ["Dishes"],
      dishes: [.deletedBy: .id(Person.second.id)]
    ),
    Race(
      testDescription: "Assigned back after its first assigner edits it",
      actions: [
        .ann(at: 10) { ann, dishes in
          try ann.write(dishes, [.title: .string("Pans"), .notifyWhenDone: .bool(true)])
        },
        .ben(at: 20) { ben, _ in try ben.edit("Dishes") { $0.list = .owner } },
      ],
      anns: ["Pans"],
      dishes: [
        .assignedBy: .id(Person.second.id), .notifyWhenDone: .bool(false),
        .notifyWhenDue: .bool(false),
      ]
    ),
    Race(
      testDescription: "Assigned back before its first assigner edits it",
      actions: [
        .ben(at: 10) { ben, _ in try ben.edit("Dishes") { $0.list = .owner } },
        .ann(at: 20) { ann, dishes in
          try ann.write(dishes, [.title: .string("Pans"), .notifyWhenDone: .bool(true)])
        },
      ],
      anns: ["Pans"],
      dishes: [
        .assignedBy: .id(Person.second.id), .notifyWhenDone: .bool(true),
        .notifyWhenDue: .bool(false),
      ]
    ),
    Race(
      testDescription: "Assigned back while its first assigner deletes it",
      actions: [
        .ann(at: 10) { ann, _ in try ann.delete("Dishes") },
        .ben(at: 20) { ben, _ in try ben.edit("Dishes") { $0.list = .owner } },
      ],
      annsDeleted: ["Dishes"]
    ),
    Race(
      testDescription: "Completed on one phone and assigned back on another",
      actions: [
        .ben(at: 10) { ben, _ in try ben.complete("Dishes") },
        .bensOther(at: 20) { ben, _ in try ben.edit("Dishes") { $0.list = .owner } },
      ],
      annsCompleted: ["Dishes"]
    ),
    Race(
      testDescription: "Completed by both people, last by its assigner",
      actions: [
        .ben(at: 10) { ben, _ in try ben.complete("Dishes") },
        .ann(at: 20) { ann, _ in try ann.complete("Dishes") },
      ],
      bensCompleted: ["Dishes"],
      dishes: [.completedAt: seconds(20), .completedBy: .id(Person.owner.id)]
    ),
    Race(
      testDescription: "Completed by both people, last by the one whose list it is on",
      actions: [
        .ann(at: 10) { ann, _ in try ann.complete("Dishes") },
        .ben(at: 20) { ben, _ in try ben.complete("Dishes") },
      ],
      bensCompleted: ["Dishes"],
      dishes: [.completedAt: seconds(20), .completedBy: .id(Person.second.id)]
    ),
    Race(
      testDescription: "Completed by the other person while its own deletes it",
      actions: [
        .ben(at: 10) { ben, _ in try ben.delete("Gift") },
        .ann(at: 20) { ann, _ in try ann.complete("Gift") },
      ],
      bens: ["Dishes", "Taxes"],
      bensDeleted: ["Gift"]
    ),
    Race(
      testDescription: "Edited by the other person while its own deletes it",
      actions: [
        .ann(at: 10) { ann, _ in try ann.edit("Gift") { $0.title = "Blue scarf" } },
        .ben(at: 20) { ben, _ in try ben.delete("Gift") },
      ],
      bens: ["Dishes", "Taxes"],
      bensDeleted: ["Blue scarf"]
    ),
    Race(
      testDescription: "Deleted by the other person while its own completes one and edits another",
      actions: [
        .ann(at: 10) { ann, _ in try ann.delete("Gift") },
        .ann(at: 11) { ann, _ in try ann.delete("Taxes") },
        .ben(at: 20) { ben, _ in try ben.complete("Gift") },
        .ben(at: 21) { ben, _ in try ben.edit("Taxes") { $0.note = "By mail" } },
      ],
      bens: ["Dishes"],
      bensDeleted: ["Taxes", "Gift"]
    ),
    // Ben has sent it to Ann's list, and moves it back.
    Race(
      testDescription: "Moved by both people to their own list, last by the one it was assigned to",
      actions: [
        .ben(at: 10) { ben, _ in try ben.edit("Dishes") { $0.list = .owner } },
        .ann(at: 20) { ann, _ in try ann.edit("Dishes") { $0.list = .owner } },
        .ben(at: 30) { ben, _ in try ben.edit("Dishes") { $0.list = .second } },
      ],
      bens: ["Dishes", "Gift", "Taxes"],
      dishes: [.list: .id(Person.second.id), .assignedBy: .id(Person.second.id)]
    ),
    Race(
      testDescription: "Moved by both people to their own list, last by its assigner",
      actions: [
        .ben(at: 10) { ben, _ in try ben.edit("Dishes") { $0.list = .owner } },
        .ben(at: 20) { ben, _ in try ben.edit("Dishes") { $0.list = .second } },
        .ann(at: 30) { ann, _ in try ann.edit("Dishes") { $0.list = .owner } },
      ],
      anns: ["Dishes"],
      dishes: [.list: .id(Person.owner.id), .assignedBy: .id(Person.owner.id)]
    ),
    Race(
      testDescription: "Completed while the other person moves it to their own list",
      actions: [
        .ben(at: 10) { ben, _ in try ben.complete("Dishes") },
        .ann(at: 20) { ann, _ in try ann.edit("Dishes") { $0.list = .owner } },
      ],
      annsCompleted: ["Dishes"],
      dishes: [.completedBy: .id(Person.second.id)]
    ),
    Race(
      testDescription: "Snoozed before its assigner changes when it is due",
      actions: [
        .ben(at: 10) { ben, dishes in try ben.write(dishes, [.snoozedUntil: snoozed]) },
        .ann(at: 20) { ann, _ in try ann.edit("Dishes") { $0.due = Due(at: minute(120)) } },
      ],
      bens: ["Gift", "Dishes", "Taxes"],
      dishes: [.due: .integer(milliseconds(minute(120))), .snoozedUntil: .null]
    ),
    Race(
      testDescription: "Snoozed after its assigner changes when it is due",
      actions: [
        .ann(at: 10) { ann, _ in try ann.edit("Dishes") { $0.due = Due(at: minute(120)) } },
        .ben(at: 20) { ben, dishes in try ben.write(dishes, [.snoozedUntil: snoozed]) },
      ],
      bens: ["Gift", "Dishes", "Taxes"],
      dishes: [.due: .integer(milliseconds(minute(120))), .snoozedUntil: snoozed]
    ),
    Race(
      testDescription: "Marked done while its assigner moves the due time",
      actions: [
        .ben(at: 10) { ben, _ in try ben.complete("Dishes") },
        .ann(at: 20) { ann, _ in try ann.edit("Dishes") { $0.due = Due(at: minute(120)) } },
      ],
      bensCompleted: ["Dishes"],
      dishes: [.due: .integer(milliseconds(minute(120)))]
    ),
    Race(
      testDescription: "Given a start on one phone and an earlier due time on the other",
      actions: [
        .ann(at: 10) { ann, _ in try ann.edit("Dishes") { $0.start = Due(at: minute(50)) } },
        .ben(at: 20) { ben, _ in try ben.edit("Dishes") { $0.due = Due(at: minute(40)) } },
      ],
      bensUpcoming: ["Dishes"],
      dishes: [
        .start: .integer(milliseconds(minute(50))), .due: .integer(milliseconds(minute(40))),
      ]
    ),
    Race(
      testDescription: "Snoozed after it was deleted",
      actions: [
        .ann(at: 10) { ann, _ in try ann.delete("Dishes") },
        .ben(at: 20) { ben, dishes in try ben.write(dishes, [.snoozedUntil: snoozed]) },
      ],
      bensDeleted: ["Dishes"]
    ),
    Race(
      testDescription: "Made private before it is assigned on another phone",
      actions: [
        .ben(at: 10) { ben, _ in try ben.edit("Gift") { $0.isPrivate = true } },
        .bensOther(at: 20) { ben, _ in try ben.edit("Gift") { $0.list = .owner } },
      ],
      anns: ["Gift"],
      bens: ["Dishes", "Taxes"]
    ),
    Race(
      testDescription: "Made private after it is assigned on another phone",
      actions: [
        .bensOther(at: 10) { ben, _ in try ben.edit("Gift") { $0.list = .owner } },
        .ben(at: 20) { ben, _ in try ben.edit("Gift") { $0.isPrivate = true } },
      ],
      anns: ["Gift"],
      bens: ["Dishes", "Taxes"]
    ),
    Race(
      testDescription: "Dragged on top before the other person assigns a task",
      actions: [
        .ben(at: 10) { ben, _ in try ben.drag("Taxes", before: "Gift") },
        .ann(at: 20) { ann, _ in try ann.add("Plumber", to: .second) },
      ],
      bens: ["Plumber", "Taxes", "Gift", "Dishes"]
    ),
    Race(
      testDescription: "Dragged on top after the other person assigns a task",
      actions: [
        .ann(at: 10) { ann, _ in try ann.add("Plumber", to: .second) },
        .ben(at: 20) { ben, _ in try ben.drag("Taxes", before: "Gift") },
      ],
      bens: ["Taxes", "Plumber", "Gift", "Dishes"]
    ),
    Race(
      testDescription: "Sorted before the other person assigns a task",
      actions: [
        .ben(at: 10) { ben, _ in try ben.household.sortByDue(.second) },
        .ann(at: 20) { ann, _ in try ann.add("Plumber", to: .second) },
      ],
      bens: ["Plumber", "Taxes", "Dishes", "Gift"]
    ),
    Race(
      testDescription: "Sorted after the other person assigns a task",
      actions: [
        .ann(at: 10) { ann, _ in try ann.add("Plumber", to: .second) },
        .ben(at: 20) { ben, _ in try ben.household.sortByDue(.second) },
      ],
      bens: ["Taxes", "Dishes", "Plumber", "Gift"]
    ),
    Race(
      testDescription: "One task dragged to the end and then, on another phone, on top",
      actions: [
        .bensOther(at: 10) { ben, _ in try ben.drag("Dishes", before: nil) },
        .ben(at: 20) { ben, _ in try ben.drag("Dishes", before: "Gift") },
      ],
      bens: ["Dishes", "Gift", "Taxes"]
    ),
    Race(
      testDescription: "One task dragged on top and then, on another phone, to the end",
      actions: [
        .ben(at: 10) { ben, _ in try ben.drag("Dishes", before: "Gift") },
        .bensOther(at: 20) { ben, _ in try ben.drag("Dishes", before: nil) },
      ],
      bens: ["Gift", "Taxes", "Dishes"]
    ),
    Race(
      testDescription: "Sorted before a task is dragged on another phone",
      actions: [
        .ben(at: 10) { ben, _ in try ben.household.sortByDue(.second) },
        .bensOther(at: 20) { ben, _ in try ben.drag("Dishes", before: nil) },
      ],
      bens: ["Taxes", "Gift", "Dishes"]
    ),
    Race(
      testDescription: "Sorted after a task is dragged on another phone",
      actions: [
        .bensOther(at: 10) { ben, _ in try ben.drag("Dishes", before: nil) },
        .ben(at: 20) { ben, _ in try ben.household.sortByDue(.second) },
      ],
      bens: ["Taxes", "Dishes", "Gift"]
    ),
    Race(
      testDescription: "Two tasks dragged by the two people",
      actions: [
        .ann(at: 10) { ann, _ in try ann.drag("Taxes", before: "Gift") },
        .ben(at: 20) { ben, _ in try ben.drag("Gift", before: nil) },
      ],
      bens: ["Taxes", "Dishes", "Gift"]
    ),
    Race(
      testDescription: "Sorted by the other person before its own drags a task",
      actions: [
        .ann(at: 10) { ann, _ in try ann.household.sortByDue(.second) },
        .ben(at: 20) { ben, _ in try ben.drag("Dishes", before: nil) },
      ],
      bens: ["Taxes", "Gift", "Dishes"]
    ),
    Race(
      testDescription: "Sorted by the other person after its own drags a task",
      actions: [
        .ben(at: 10) { ben, _ in try ben.drag("Dishes", before: nil) },
        .ann(at: 20) { ann, _ in try ann.household.sortByDue(.second) },
      ],
      bens: ["Taxes", "Dishes", "Gift"]
    ),
    Race(
      testDescription: "Both people adding to the list while its person reorders it",
      actions: [
        .ann(at: 10) { ann, _ in try ann.add("Plumber", to: .second) },
        .ben(at: 11) { ben, _ in try ben.drag("Dishes", before: "Gift") },
        .bensOther(at: 12) { ben, _ in try ben.add("Rake", to: .second) },
        .ann(at: 13) { ann, _ in try ann.add("Gutters", to: .second) },
        .ben(at: 14) { ben, _ in try ben.drag("Gift", before: nil) },
        .ben(at: 15) { ben, _ in try ben.add("Library", to: .second) },
      ],
      bens: ["Library", "Gutters", "Rake", "Dishes", "Plumber", "Taxes", "Gift"]
    ),
  ]

  private static let snoozed = FieldValue.integer(milliseconds(minute(80)))

  // A time this many seconds after the phones' start, as a task holds one.
  private static func seconds(_ seconds: Int) -> FieldValue {
    .integer(milliseconds(PhoneTime.start) + seconds * 1000)
  }

  @Test(arguments: races, [false, true])
  func everyPhoneShowsTheSame(race: Race, lastSyncsFirst: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      ben.time.set(-30)
      try ben.add("Taxes", to: .second, due: Due(at: minute(30)))
      ann.time.set(-20)
      try ann.add("Dishes", to: .second, due: Due(at: minute(60)))
      ben.time.set(-10)
      try ben.add("Gift", to: .second)
      let dishes = try ann.task("Dishes").id
      #expect(try await server.settle(ann, ben, other) == [])

      for action in race.actions {
        let phone =
          switch action.phone {
          case .ann: ann
          case .ben: ben
          case .bensOther: other
          }
        phone.time.set(action.time)
        try action.act(phone, dishes)
      }
      let (first, last) = lastSyncsFirst ? (other, ann) : (ann, other)
      #expect(try await server.settle(first, ben, last) == [])

      for phone in [ann, ben, other] {
        #expect(try phone.open(.owner) == race.anns)
        #expect(try phone.completed(.owner) == race.annsCompleted)
        #expect(try phone.open(.second) == race.bens)
        #expect(try phone.upcoming(.second) == race.bensUpcoming)
        #expect(try phone.completed(.second) == race.bensCompleted)
        #expect(try phone.deleted(.owner) == race.annsDeleted)
        #expect(try phone.deleted(.second) == race.bensDeleted)
        let record = try #require(try phone.record(.task, dishes))
        for (field, value) in race.dishes { #expect(record.value(field) == value, "\(field)") }
      }
    }
  }

  // Both know that the dishes are deleted. Ben puts them back while Ann does so too and then deletes them
  // again.
  @Test(arguments: [(restore: 20, again: 30), (30, 20)], [false, true])
  func putBackWhileTheOtherPersonDeletesItAgain(
    seconds: (restore: Int, again: Int),
    isBenFirst: Bool
  ) async throws {
    try await withPhones { server, ann, ben, other in
      try ann.add("Dishes", to: .second)
      try ann.delete("Dishes")
      #expect(try await server.settle(ann, ben, other) == [])
      ann.time.set(10)
      try ann.restore("Dishes")
      ann.time.set(seconds.again)
      try ann.delete("Dishes")
      ben.time.set(seconds.restore)
      try ben.restore("Dishes")
      let order = isBenFirst ? [ben, ann, other] : [ann, ben, other]
      #expect(try await server.settle(order[0], order[1], order[2]) == [])
      let isDeleted = seconds.again > seconds.restore
      for phone in order {
        #expect(try phone.open(.second) == (isDeleted ? [] : ["Dishes"]))
        #expect(try phone.deleted(.second) == (isDeleted ? ["Dishes"] : []))
        let deleters = try phone.list(of: .second).deleted.map(\.deletedBy)
        #expect(deleters == (isDeleted ? [.owner] : []))
      }
    }
  }

  // Ben's phone knows the task only from its notification, so it writes that field alone, and shows
  // the task once a pull brings the rest.
  @Test(arguments: [FieldName.completedAt, .snoozedUntil])
  func markedDoneOrSnoozedBeforeThePhoneHasPulledIt(field: FieldName) async throws {
    try await withPhones { server, ann, ben, other in
      try ann.add("Dishes", to: .second)
      #expect(await ann.sync() == .synced)
      let dishes = try ann.task("Dishes").id
      ben.time.set(10)
      try ben.write(dishes, [field: Self.snoozed])
      #expect(try ben.open(.second).isEmpty && ben.completed(.second).isEmpty)

      #expect(try await server.settle(ben, ann, other) == [])
      for phone in [ann, ben, other] {
        let isDone = field == .completedAt
        #expect(try phone.open(.second) == (isDone ? [] : ["Dishes"]))
        #expect(try phone.completed(.second) == (isDone ? ["Dishes"] : []))
        #expect(try phone.record(.task, dishes)?.value(field) == Self.snoozed)
      }
    }
  }

  // Ben's phone has the build before tasks said who completed them, which syncs all the same. What it
  // completes names nobody.
  @Test func anOlderBuildSyncsWithNoNames() async throws {
    try await withPhones { server, ann, ben, other in
      ben.link.hide([.task: [.completedBy]])
      // His phone can't match its feed, which holds fields it doesn't know.
      func settle() async throws {
        for phone in [ben, ann, other, ben] { #expect(await phone.sync() == .synced) }
        #expect(try await server.settle(ann, other) == [])
      }
      func expect(_ completed: [String], by completers: [Person?]) throws {
        for phone in [ann, ben, other] { #expect(try phone.completed(.second) == completed) }
        for phone in [ann, other] {
          #expect(try phone.list(of: .second).completed.map(\.completedBy) == completers)
        }
      }
      for title in ["Dishes", "Rake", "Gutters"] { try ben.add(title, to: .second) }
      try await settle()
      ben.time.set(10)
      try ben.complete("Dishes")
      ann.time.set(20)
      try ann.complete("Rake")
      try ann.edit("Gutters") { $0.list = .owner }
      try await settle()
      try expect(["Rake", "Dishes"], by: [.owner, nil])
      #expect(try ben.open(.owner) == ["Gutters"])

      // Ann's name doesn't stay on what Ben's phone then completes.
      ben.time.set(30)
      try ben.household.setCompleted(ben.task("Rake").id, false)
      try ben.complete("Rake")
      try await settle()
      try expect(["Rake", "Dishes"], by: [nil, nil])
    }
  }

  // Ben's phone has the build before deleted tasks could be put back. It shows a task again once Ann puts
  // it back, and what it deletes itself names nobody.
  @Test func anOlderBuildShowsATaskAgainOnceItIsPutBack() async throws {
    try await withPhones { server, ann, ben, other in
      ben.link.hide([.task: [.deletedBy]])
      func settle() async throws {
        for phone in [ben, ann, other, ben] { #expect(await phone.sync() == .synced) }
        #expect(try await server.settle(ann, other) == [])
      }
      func expectDeleted(_ title: String, by deleter: Person?) throws {
        for phone in [ann, ben, other] { #expect(try phone.open(.second).isEmpty) }
        for phone in [ann, other] {
          #expect(try phone.deleted(.second) == [title])
          #expect(try phone.list(of: .second).deleted.map(\.deletedBy) == [deleter])
        }
      }
      try ben.add("Dishes", to: .second)
      try await settle()
      ann.time.set(10)
      try ann.delete("Dishes")
      try await settle()
      try expectDeleted("Dishes", by: .owner)
      ann.time.set(20)
      try ann.restore("Dishes")
      try await settle()
      for phone in [ann, ben, other] { #expect(try phone.open(.second) == ["Dishes"]) }

      // Ann's name doesn't stay on it.
      ben.time.set(30)
      try ben.delete("Dishes")
      try await settle()
      try expectDeleted("Dishes", by: nil)
      other.time.set(40)
      try other.restore("Dishes")
      try await settle()
      for phone in [ann, ben, other] { #expect(try phone.open(.second) == ["Dishes"]) }
    }
  }

  // Neither person's edit ends the back and forth, and each assignment puts it on the other's list.
  @Test func aTaskGoesBackAndForth() async throws {
    try await withPhones { server, ann, ben, other in
      try ann.add("Dishes", to: .second)
      #expect(try await server.settle(ann, ben, other) == [])
      #expect(try ben.task("Dishes").assignedBy == .owner)
      ben.time.set(10)
      try ben.edit("Dishes") { $0.list = .owner }
      #expect(try await server.settle(ben, ann, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.open(.owner) == ["Dishes"] && phone.open(.second).isEmpty)
        #expect(try phone.task("Dishes").assignedBy == .second)
      }
      ann.time.set(20)
      try ann.edit("Dishes") { $0.list = .second }
      #expect(try await server.settle(ann, ben, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.open(.owner).isEmpty && phone.open(.second) == ["Dishes"])
        #expect(try phone.task("Dishes").assignedBy == .owner)
      }
    }
  }
}
