import AppSync
import FakeAPNs
import Foundation
import HTTPTypes
import HoneydoServer
import HoneydoSync
import Testing

// What the server makes of templates, and of the entries that phones make from them.
@Suite(.timeLimit(.minutes(5)))
struct TemplateTests {
  // One that is due at 1:00 PM on the day its wait ends, assigned to Ben, as Ann's phone makes it.
  private static func template(_ id: UUID, by ann: Phone, at time: Int) -> SyncRecord {
    let dates = TemplateDates(
      start: nil,
      due: Offset(days: 0, minute: 13 * 60),
      notifyAt: Offset(days: -2, minute: 13 * 60)
    )
    let values: [FieldName: FieldValue] = [
      .title: .string("Trash"), .list: .id(Person.second.id), .assignedBy: .id(Person.owner.id),
      .notifyWhenDue: .bool(true), .notifyWhenDone: .bool(true),
    ]
    let clock = SyncClock(time: time, counter: 0, phone: ann.id)
    return SyncRecord(
      type: .template,
      id: id,
      fields: values.merging(dates.values) { $1 }.mapValues { SyncField($0, clock: clock) }
    )
  }

  // An entry that Ben's phone made when he checked off another, which nobody assigned him just then.
  private static func entry(
    _ id: UUID,
    of template: UUID,
    by ben: Phone,
    at time: Int,
    _ dates: [FieldName: FieldValue]
  ) -> SyncRecord {
    let values: [FieldName: FieldValue] = [
      .title: .string("Trash"), .list: .id(Person.second.id), .assignedBy: .id(Person.owner.id),
      .notifyWhenDue: .bool(true), .notifyWhenDone: .bool(true), .template: .id(template),
    ]
    let clock = SyncClock.making(at: time, on: ben.id)
    return SyncRecord(
      type: .task,
      id: id,
      fields: values.merging(dates) { $1 }.mapValues { SyncField($0, clock: clock) }
    )
  }

  private static func push(_ record: SyncRecord, by phone: Phone) async throws {
    let answer = try await phone.push(record)
    #expect(answer.status == .ok && answer.isEmpty, "\(answer.text)")
  }

  // It is on nobody's list, so its day comes with no notification, and no badge counts it.
  @Test func aTemplateNotifiesNobody() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        try await Self.push(Self.template(UUID(), by: run.ann, at: noon), by: run.ann)
        try await run.expectSent([])
        run.advance(by: 2 * hour)
        try await run.expectSent([])
        run.advance(by: day)
        try await run.expectSent([])
      }
    }
  }

  // It reminds as any task does, but not of a time from before the check-off that it came of.
  @Test func aMadeEntryRemindsOnlyOfWhatIsAhead() async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let (template, entry) = (UUID(), UUID())
        try await Self.push(Self.template(template, by: run.ann, at: noon - day), by: run.ann)
        try await Self.push(
          Self.entry(
            entry,
            of: template,
            by: run.ben,
            at: noon,
            [.due: .integer(noon + day + hour), .notifyAt: .integer(noon - day + hour)]
          ),
          by: run.ben
        )
        try await run.expectSent([])
        run.advance(by: 12 * hour)
        try await run.expectSent(["Ben: (1)"])
        run.advance(by: 13 * hour)
        try await run.expectSent(["Ben: Trash / Due now (1)"])
        try await run.ben.complete(entry, at: run.clock.time)
        try await run.expectSent(["Ann: Ben finished a task / Trash (0)"])
      }
    }
  }

  // Ben skipped the turn on one phone, and did it by the other, in either order. It counts as done.
  @Test(arguments: [false, true])
  func anEntryThatWasSkippedAndDoneIsDone(isSkippedLast: Bool) async throws {
    try await NotifiedHousehold.with { household in
      try await household.session { run in
        try await run.register()
        let (template, entry) = (UUID(), UUID())
        try await Self.push(Self.template(template, by: run.ann, at: noon - day), by: run.ann)
        try await Self.push(
          Self.entry(
            entry,
            of: template,
            by: run.ben,
            at: noon - 1,
            [.due: .integer(noon + hour)]
          ),
          by: run.ben
        )
        let other = Phone(run.ben.client, .second)
        func skip(at time: Int) async throws {
          try await other.edit(
            entry,
            at: time,
            [.deleted: .bool(true), .deletedBy: .id(other.person.id), .skipped: .bool(true)]
          )
        }
        if !isSkippedLast {
          try await skip(at: noon + 1)
          try await run.expectSent(["Ben: (0)"])
        } else {
          _ = try await run.sent()
        }
        try await run.ben.complete(entry, at: noon + 2)
        try await run.expectSent(["Ann: Ben finished a task / Trash (0)"])
        if isSkippedLast {
          try await skip(at: noon + 3)
          try await run.expectSent([])
        }
        run.advance(by: hour)
        try await run.expectSent([])
      }
    }
  }
}
