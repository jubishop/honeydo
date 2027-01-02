import AppSync
import Foundation
import HoneydoSync
import Testing

// Which writes to a task the server takes.
struct ValidationTests {
  private static let owner = JSONValue.string(Person.owner.id.uuidString)
  private static let stranger = JSONValue.string("5E000000-0000-4000-8000-000000000000")
  private static let photo = PhotoAddress.of("jpeg".utf8)

  // A rule for Tuesdays and Fridays, with some of what it holds replaced.
  private static func rule(_ others: [String: JSONValue] = [:]) -> JSONValue {
    let members: [String: JSONValue] = [
      "from": .string("schedule"), "every": .integer(1), "unit": .string("week"),
      "days": .array([.integer(3), .integer(6)]), "missed": .string("keep"),
      "zone": .string("America/Los_Angeles"),
    ]
    return .object(members.merging(others) { $1 })
  }

  // Every 2 hours, with some of what it holds replaced.
  private static func interval(_ others: [String: JSONValue] = [:]) -> JSONValue {
    let members: [String: JSONValue] = [
      "every": .integer(2), "unit": .string("hour"), "zone": .string("America/Los_Angeles"),
    ]
    return .object(members.merging(others) { $1 })
  }

  private static func history(_ done: [JSONValue], _ undo: [JSONValue]) -> JSONValue {
    .object(["done": .array(done), "undo": .array(undo)])
  }

  // One of two texts and a list of both.
  private static func itemHistory(
    _ turns: [JSONValue],
    lists: [JSONValue] = [.array([.integer(1), .integer(0)])]
  ) -> JSONValue {
    .object([
      "texts": .array([.string("Floss"), .string("Stretch")]), "lists": .array(lists),
      "turns": .array(turns),
    ])
  }

  private static func turn(
    _ key: JSONValue,
    list: Int = 0,
    checked: JSONValue = .string("1")
  ) -> JSONValue {
    .array([key, .integer(list), checked])
  }

  // One turn of a project, for one of its tasks.
  private static func turnChecks(_ others: [String: JSONValue] = [:]) -> JSONValue {
    let turn: [String: JSONValue] = ["done": .integer(5), "checked": .array([])]
    return .object(["turns": .array([.object(turn.merging(others) { $1 })])])
  }

  // A checklist of one item with these fields.
  private static func checklist(_ fields: [String: JSONValue]) -> JSONValue {
    .object([
      "8B000000-0000-4000-8000-000000000000": .object(
        fields.mapValues { .object(["value": $0, "clock": .string(clock)]) }
      )
    ])
  }

  private static let clock = "5:0:1A000000-0000-4000-8000-000000000000"

  // Why the server refuses a write of one field, or nil when it takes it. Every write here is of
  // some of a task's fields, to one the server lacks, which a phone may push too.
  private static func reason(_ field: String, _ value: JSONValue) -> RejectionReason? {
    let wire = WireRecord(
      type: "task",
      id: "7A000000-0000-4000-8000-000000000000",
      fields: [field: WireField(value: value, clock: clock)]
    )
    do throws(RejectionReason) {
      let task = try SyncRecord(pushed: wire, in: honeydo)
      try task.validate(against: nil)
      #expect(WireRecord(task) == wire)
      return nil
    } catch {
      return error
    }
  }

  @Test(
    arguments: [
      ("title", .string("Call the plumber")), ("title", .string(text(200))),
      ("title", .string("  \(text(200))\n")), ("note", .string("")), ("note", .string(text(5_000))),
      ("list", owner), ("assignedBy", owner), ("private", .bool(true)),
      ("hiddenByOwner", .bool(true)), ("hiddenBySecond", .bool(false)),
      ("position", .string("5")), ("position", .string("1798156800000500001")),
      ("position", .string(String(repeating: "9", count: 100))),
      ("start", .string("2026-12-25")), ("start", .integer(1_798_156_800_000)), ("start", .null),
      ("due", .string("2026-12-25")), ("due", .integer(1_798_156_800_000)), ("due", .null),
      ("someday", .bool(true)), ("someday", .bool(false)),
      ("repeats", .null), ("repeats", rule()), ("repeats", rule(["missed": .string("every")])),
      ("repeats", rule(["unit": .string("day"), "days": .null, "every": .integer(999)])),
      ("repeats", rule(["unit": .string("month"), "days": .array([.integer(32)])])),
      ("repeats", rule(["unit": .string("year"), "days": .array([.string("02-29")])])),
      ("repeats", rule(["from": .string("done"), "days": .null, "missed": .null])),
      ("repeats", rule(["from": .string("another"), "template": owner])),
      ("movedFrom", .string("2026-12-25")), ("movedFrom", .null),
      ("usual", .null), ("usual", .object(["start": .null, "due": .string("2026-12-25")])),
      ("usual", .object(["due": .integer(5), "notifyAt": .integer(4)])),
      ("history", history([], [])), ("history", history([.integer(5)], [])),
      ("history", history([.integer(5)], [.object([:])])),
      (
        "history",
        history(
          [.integer(5), .integer(9)],
          [
            .object([
              "start": .integer(3), "due": .string("2026-12-25"), "notifyAt": .integer(4),
              "movedFrom": .string("2026-12-22"), "usual": .object(["start": .null]),
              "position": .string("5"), "completedBy": owner, "checked": .array([owner]),
            ])
          ]
        )
      ),
      ("itemHistory", itemHistory([])),
      ("itemHistory", itemHistory([turn(.integer(5)), turn(.string("2026-12-25"))])),
      // A task with an item beneath it, then one without.
      (
        "itemHistory",
        itemHistory(
          [turn(.integer(5), checked: .string("7"))],
          lists: [.array([.array([.integer(1), .array([.integer(0)])]), .integer(0)])]
        )
      ),
      ("isProject", .bool(true)), ("project", owner), ("project", .null),
      ("turnChecks", .object([:])), ("turnChecks", turnChecks()),
      (
        "turnChecks",
        turnChecks(["completedAt": .integer(4), "completedBy": owner, "checked": .array([owner])])
      ),
      ("deletedTasks", .array([])), ("deletedTasks", .array([owner])),
      ("checklist", .object([:])),
      (
        "checklist",
        checklist(["text": .string(text(200)), "done": .bool(true), "position": .string("5")])
      ),
      ("checklist", .object(["8B000000-0000-4000-8000-000000000000": .string(clock)])),
      ("photo", .string(photo)), ("photo", .null),
      ("completedAt", .integer(1_798_156_800_000)), ("completedAt", .null), ("completedBy", owner),
      ("notifyWhenStarts", .bool(true)), ("notifyWhenDue", .bool(true)),
      ("notifyAt", .integer(1_798_156_800_000)),
      ("notifyAt", .null),
      ("remindEvery", .null), ("remindEvery", interval()),
      ("remindEvery", interval(["every": .integer(999), "unit": .string("year")])),
      ("notifyNow", .bool(true)), ("notifyWhenDone", .bool(true)),
      ("snoozedUntil", .integer(1_798_156_800_000)), ("snoozedUntil", .null),
      ("deleted", .bool(true)), ("deleted", .bool(false)), ("deletedBy", owner),
      ("template", owner), ("template", .null), ("timesPutBack", .integer(2)),
      ("scheduled", .integer(0)), ("skipped", .bool(true)), ("takenBack", .bool(true)),
    ] as [(String, JSONValue)]
  )
  func takes(_ field: String, _ value: JSONValue) {
    #expect(Self.reason(field, value) == nil)
  }

  @Test(
    arguments: [
      ("title", .string("")), ("title", .string(" \n")), ("title", .string(text(201))),
      ("note", .string(text(5_001))), ("list", stranger), ("assignedBy", stranger),
      ("completedBy", stranger), ("deletedBy", stranger),
      ("position", .string("0")), ("position", .string("1798156800000500000")),
      ("position", .string(String(repeating: "9", count: 101))),
      ("checklist", checklist(["text": .string(" ")])),
      ("checklist", checklist(["text": .string(text(201))])),
      ("checklist", checklist(["position": .string("50")])),
    ] as [(String, JSONValue)]
  )
  func refusesOutsideTheLimits(_ field: String, _ value: JSONValue) {
    #expect(Self.reason(field, value) == .outsideLimits)
  }

  @Test(
    arguments: [
      ("title", .null), ("list", .null), ("assignedBy", .null), ("private", .null),
      ("hiddenByOwner", .null), ("hiddenBySecond", owner),
      ("position", .string("")), ("position", .string("12a")), ("position", .integer(5)),
      ("start", .string("tomorrow")), ("due", .string("tomorrow")),
      ("due", .string("2026-02-29")), ("due", .number(1.5)), ("someday", .null),
      ("repeats", .string("weekly")), ("repeats", .object([:])),
      ("repeats", rule(["from": .string("start")])), ("repeats", rule(["every": .integer(0)])),
      ("repeats", rule(["every": .integer(1_000)])), ("repeats", rule(["unit": .string("hour")])),
      ("repeats", rule(["days": .array([])])), ("repeats", rule(["days": .null])),
      ("repeats", rule(["days": .array([.integer(8)])])),
      ("repeats", rule(["unit": .string("month"), "days": .array([.integer(33)])])),
      ("repeats", rule(["unit": .string("year"), "days": .array([.string("02-30")])])),
      ("repeats", rule(["missed": .string("skip")])), ("repeats", rule(["zone": .string("")])),
      ("repeats", rule(["from": .string("another")])),
      ("repeats", rule(["from": .string("another"), "template": .string("Bathroom")])),
      ("repeats", rule(["from": .string("another"), "template": owner, "every": .integer(0)])),
      ("movedFrom", .string("Tuesday")), ("movedFrom", .integer(1_798_156_800_000)),
      ("usual", .string("2026-12-25")), ("usual", .object(["start": .string("Tuesday")])),
      ("usual", .object(["notifyAt": .string("2026-12-25")])),
      ("history", .null), ("history", .object([:])),
      ("history", history([.string("2026-12-25")], [])), ("history", history([], [.object([:])])),
      ("history", history([.integer(5)], [.object(["due": .string("2026-02-29")])])),
      ("history", history([.integer(5)], [.object(["movedFrom": .integer(3)])])),
      ("history", history([.integer(5)], [.object(["usual": .object(["due": .bool(true)])])])),
      ("history", history([.integer(5)], [.object(["completedBy": stranger])])),
      ("history", history([.integer(5)], [.object(["checked": .array([.integer(5)])])])),
      ("itemHistory", .null), ("itemHistory", .object([:])),
      ("itemHistory", itemHistory([turn(.string("Tuesday"))])),
      ("itemHistory", itemHistory([turn(.integer(5), list: 1)])),
      ("itemHistory", itemHistory([turn(.integer(5), checked: .string("11"))])),
      ("itemHistory", itemHistory([turn(.integer(5), checked: .string("x"))])),
      ("itemHistory", itemHistory([], lists: [.array([.integer(2)])])),
      ("itemHistory", itemHistory([], lists: [.array([.array([.integer(0)])])])),
      (
        "itemHistory",
        itemHistory([], lists: [.array([.array([.integer(0), .array([.integer(2)])])])])
      ),
      (
        "itemHistory",
        itemHistory(
          [turn(.integer(5), checked: .string("11"))],
          lists: [.array([.array([.integer(1), .array([.integer(0)])])])]
        )
      ),
      ("isProject", .null), ("project", .string("Garden")),
      ("turnChecks", .null), ("turnChecks", .object(["done": .integer(5)])),
      ("turnChecks", turnChecks(["done": .string("2026-12-25")])),
      ("turnChecks", turnChecks(["completedBy": stranger])),
      ("turnChecks", turnChecks(["checked": .array([.integer(5)])])),
      ("turnChecks", .object(["turns": .array([]), "passed": .array([.integer(5)])])),
      ("deletedTasks", .null), ("deletedTasks", .array([owner, owner])),
      ("checklist", .null), ("checklist", checklist(["done": .string("yes")])),
      ("completedBy", .null),
      ("photo", .string("photo.jpg")), ("completedAt", .bool(true)),
      ("remindEvery", .integer(2)), ("remindEvery", .object([:])),
      ("remindEvery", interval(["every": .integer(0)])),
      ("remindEvery", interval(["every": .integer(1_000)])),
      ("remindEvery", interval(["unit": .string("minute")])),
      ("remindEvery", interval(["zone": .string("")])),
      ("notifyAt", .string("2026-12-25")), ("snoozedUntil", .string("2026-12-25")),
      ("deleted", .null), ("deletedBy", .null), ("template", .string("Bathroom")),
      ("timesPutBack", .null), ("scheduled", .bool(true)), ("skipped", .null),
      ("takenBack", .integer(1)),
    ] as [(String, JSONValue)]
  )
  func refusesAnotherKindOfValue(_ field: String, _ value: JSONValue) {
    #expect(Self.reason(field, value) == .invalidValue)
  }

  private static func text(_ length: Int) -> String { String(repeating: "a", count: length) }
}
