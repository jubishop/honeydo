import AppSync
import Foundation
import HoneydoSync
import Testing

// Which writes to a task the server takes.
struct ValidationTests {
  private static let owner = JSONValue.string(Person.owner.id.uuidString)
  private static let stranger = JSONValue.string("5E000000-0000-4000-8000-000000000000")
  private static let photo = PhotoAddress.of("jpeg".utf8)

  // Why the server refuses a write of one field, or nil when it takes it. Every write here is of
  // some of a task's fields, to one the server lacks, which a phone may push too.
  private static func reason(_ field: String, _ value: JSONValue) -> RejectionReason? {
    let clock = "5:0:1A000000-0000-4000-8000-000000000000"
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
      ("position", .string("5")), ("position", .string("1798156800000500001")),
      ("position", .string(String(repeating: "9", count: 100))),
      ("start", .string("2026-12-25")), ("start", .integer(1_798_156_800_000)), ("start", .null),
      ("due", .string("2026-12-25")), ("due", .integer(1_798_156_800_000)), ("due", .null),
      ("photo", .string(photo)), ("photo", .null),
      ("completedAt", .integer(1_798_156_800_000)), ("completedAt", .null),
      ("notifyWhenStarts", .bool(true)), ("notifyWhenDue", .bool(true)),
      ("notifyAt", .integer(1_798_156_800_000)),
      ("notifyAt", .null),
      ("notifyNow", .bool(true)), ("notifyWhenDone", .bool(true)),
      ("snoozedUntil", .integer(1_798_156_800_000)), ("snoozedUntil", .null),
      ("deleted", .bool(true)),
    ] as [(String, JSONValue)]
  )
  func takes(_ field: String, _ value: JSONValue) {
    #expect(Self.reason(field, value) == nil)
  }

  @Test(
    arguments: [
      ("title", .string("")), ("title", .string(" \n")), ("title", .string(text(201))),
      ("note", .string(text(5_001))), ("list", stranger), ("assignedBy", stranger),
      ("position", .string("0")), ("position", .string("1798156800000500000")),
      ("position", .string(String(repeating: "9", count: 101))),
    ] as [(String, JSONValue)]
  )
  func refusesOutsideTheLimits(_ field: String, _ value: JSONValue) {
    #expect(Self.reason(field, value) == .outsideLimits)
  }

  @Test(
    arguments: [
      ("title", .null), ("list", .null), ("assignedBy", .null), ("private", .null),
      ("position", .string("")), ("position", .string("12a")), ("position", .integer(5)),
      ("start", .string("tomorrow")), ("due", .string("tomorrow")),
      ("due", .string("2026-02-29")), ("due", .number(1.5)),
      ("photo", .string("photo.jpg")), ("completedAt", .bool(true)),
      ("notifyAt", .string("2026-12-25")), ("snoozedUntil", .string("2026-12-25")),
      ("deleted", .null),
    ] as [(String, JSONValue)]
  )
  func refusesAnotherKindOfValue(_ field: String, _ value: JSONValue) {
    #expect(Self.reason(field, value) == .invalidValue)
  }

  private static func text(_ length: Int) -> String { String(repeating: "a", count: length) }
}
