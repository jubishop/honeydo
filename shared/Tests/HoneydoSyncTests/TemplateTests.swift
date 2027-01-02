import AppSync
import Foundation
import HoneydoSync
import Testing

// A task that schedules another one, and the template that the other's entries are made from.
struct TemplateTests {
  private static let kitchen = uuid("7A000000-0000-4000-8000-000000000001")
  private static let bathroom = uuid("7A000000-0000-4000-8000-000000000002")
  private static let zone = "America/Los_Angeles"
  private static let calendar = Pick(template: bathroom, every: 1, .day, zone: zone).calendar

  private static func clock(_ minute: Int, _ install: Install = .owners) -> SyncClock {
    SyncClock(time: time(minute), counter: 0, phone: install.id)
  }

  private static func record(
    _ type: RecordType,
    _ values: [FieldName: FieldValue],
    _ clock: SyncClock = clock(0)
  ) -> SyncRecord {
    SyncRecord(type: type, id: kitchen, fields: values.mapValues { SyncField($0, clock: clock) })
  }

  private static func record(
    _ values: [FieldName: FieldValue],
    _ clock: SyncClock = clock(0)
  ) -> SyncRecord { record(.task, values, clock) }

  private static func day(_ text: String) throws -> Day { try #require(Day(text)) }

  @Test func readsAPickAsNoRule() throws {
    let pick = Pick(template: Self.bathroom, every: 3, .day, zone: Self.zone)
    #expect(Pick(pick.value) == pick)
    #expect(RepeatRule(pick.value) == nil)
    let rule = RepeatRule(every: 3, .done(.day), zone: Self.zone)
    #expect(Pick(rule.value) == nil)
    #expect(Pick(.null) == nil)

    let task = Self.record([.repeats: pick.value])
    #expect(task.pick == pick)
    #expect(task.repeats == nil)
    // One in a project schedules nothing, whatever it holds.
    #expect(Self.record([.repeats: pick.value, .project: .id(Self.bathroom)]).pick == nil)
  }

  @Test(
    arguments: [
      (3, RepeatRule.Unit.day, "2027-01-04"), (2, .week, "2027-01-15"), (1, .month, "2027-02-01"),
      (1, .year, "2028-01-01"),
    ]
  )
  func waitsFromTheCheckOff(every: Int, unit: RepeatRule.Unit, day: String) throws {
    let pick = Pick(template: Self.bathroom, every: every, unit, zone: Self.zone)
    #expect(pick.day(after: try Self.day("2027-01-01")) == Day(day))
  }

  // Skipped early, the wait counts from the task's own date.
  @Test(
    arguments: [
      (nil, nil, "2027-01-01"), ("2027-01-04", nil, "2027-01-04"),
      ("2027-01-04", "2027-01-06", "2027-01-04"), (nil, "2027-01-06", "2027-01-06"),
      ("2026-12-28", "2027-01-06", "2027-01-01"), ("2026-12-28", nil, "2027-01-01"),
    ] as [(String?, String?, String)]
  )
  func waitsFromTheDayOfASkippedOne(start: String?, due: String?, day: String) throws {
    let pick = Pick(template: Self.bathroom, every: 3, .day, zone: Self.zone)
    let turn = Turn(
      start: start.flatMap(Day.init).map(Due.day),
      due: due.flatMap(Day.init).map(Due.day)
    )
    let noon = try Self.day("2027-01-01").start(in: Self.calendar) + 43_200
    #expect(pick.day(skipping: turn, at: noon) == Day(day))
  }

  // A date of its own, and what the template holds for it.
  struct Dated: Sendable, CustomTestStringConvertible {
    let testDescription: String
    var start: Offset?
    var due: Offset?
    var notifyAt: Offset?
    // How the turn it was made from reads, with times by their distance from midnight of January 1.
    let from: @Sendable (Calendar) -> Turn
  }

  private static let friday = "2027-01-01"

  private static func at(_ day: String, _ hour: Int, _ calendar: Calendar) -> Due {
    guard let day = Day(day) else { fatalError("\(day) is not a day") }
    return Offset(days: 0, minute: hour * 60).due(from: day, in: calendar)
  }

  private static func on(_ day: String) -> Due? { Day(day).map(Due.day) }

  @Test(
    arguments: [
      Dated(testDescription: "no dates", start: Offset(days: 0)) { _ in Turn() },
      // As "First" has it, which then begins on that day.
      Dated(
        testDescription: "only a time to notify",
        start: Offset(days: 0),
        notifyAt: Offset(days: 0, minute: 1080)
      ) { calendar in
        Turn(notifyAt: at(friday, 18, calendar).time)
      },
      Dated(testDescription: "a start", start: Offset(days: 0)) { _ in Turn(start: on(friday)) },
      Dated(testDescription: "only a due date", due: Offset(days: 0)) { _ in
        Turn(due: on(friday))
      },
      Dated(testDescription: "both", start: Offset(days: 0), due: Offset(days: 2)) { _ in
        Turn(start: on(friday), due: on("2027-01-03"))
      },
      Dated(
        testDescription: "times",
        start: Offset(days: 0, minute: 540),
        due: Offset(days: 1, minute: 1020),
        notifyAt: Offset(days: -1, minute: 1080)
      ) { calendar in
        Turn(
          start: at(friday, 9, calendar),
          due: at("2027-01-02", 17, calendar),
          notifyAt: at("2026-12-31", 18, calendar).time
        )
      },
    ]
  )
  func countsATemplatesDatesFromTheDayTheWaitEnds(dated: Dated) throws {
    let dates = TemplateDates(dated.from(Self.calendar), in: Self.calendar)
    #expect(dates == TemplateDates(start: dated.start, due: dated.due, notifyAt: dated.notifyAt))
    let template = Self.record(.template, dates.values)
    #expect(template.templateDates == dates)
  }

  // Clock times hold when the clocks change, as they do on March 14.
  @Test func givesAnEntryItsDates() throws {
    let dates = TemplateDates(
      start: Offset(days: 0, minute: 540),
      due: Offset(days: 2),
      notifyAt: Offset(days: -1, minute: 1080)
    )
    let turn = dates.turn(on: try Self.day("2027-03-14"), in: Self.calendar)
    #expect(turn.start == Self.at("2027-03-14", 9, Self.calendar))
    #expect(turn.due == Self.on("2027-03-16"))
    #expect(turn.notifyAt == Self.at("2027-03-13", 18, Self.calendar).time)
  }

  // Edits on two phones can merge into dates that no form makes.
  @Test func alwaysHasADateOnTheDay() {
    let neither = Self.record(.template, [.start: .null, .due: .null]).templateDates
    #expect(neither == TemplateDates(start: Offset(days: 0), due: nil, notifyAt: nil))
    let alone = Self.record(.template, [.start: .null, .due: Offset(days: 2).value]).templateDates
    #expect(alone.due == Offset(days: 0))
  }

  // Every phone finds the same template for a task, and the same next entry for a check-off.
  @Test func derivesTheIDs() {
    var task = Self.record([.title: .string("Kitchen")])
    let first = task.templateID
    #expect(first == Self.record([.title: .string("Kitchen, deep")]).templateID)
    #expect(first != task.nextEntryID)

    // An entry that a template made has that one's.
    var entry = Self.record([.template: .id(Self.bathroom)])
    #expect(entry.templateID == Self.bathroom)
    // Cut from it, the entry is a task of its own, and so is one that it was made from.
    entry.merge([.template: SyncField(.null, clock: Self.clock(5))])
    task.merge([.template: SyncField(.null, clock: Self.clock(5))])
    #expect(entry.templateID != Self.bathroom)
    #expect(task.templateID != first)
    #expect(task.templateID == entry.templateID)

    // Put back, its next check-off makes another entry.
    let next = task.nextEntryID
    task.merge([.timesPutBack: SyncField(.integer(1), clock: Self.clock(6))])
    #expect(task.nextEntryID != next)
  }

  @Test func countsASkippedOneThatWasCheckedOffAsDone() {
    let gone: [FieldName: FieldValue] = [
      .deleted: .bool(true), .deletedBy: .id(Person.owner.id), .skipped: .bool(true),
    ]
    var task = Self.record(gone, Self.clock(5))
    #expect(task.isDeleted)
    #expect(task.isSkipped)
    #expect(task.deleter == .owner)
    task.merge([.completedAt: SyncField(.integer(time(3)), clock: Self.clock(3, .seconds))])
    #expect(!task.isDeleted)
    #expect(!task.isSkipped)

    // One that someone deleted later is gone, and wasn't skipped.
    let deletion: [FieldName: FieldValue] = [
      .deleted: .bool(true), .deletedBy: .id(Person.second.id),
    ]
    task.merge(deletion.mapValues { SyncField($0, clock: Self.clock(6)) })
    #expect(task.isDeleted)
    #expect(!task.isSkipped)
  }

  // A phone that hadn't heard that someone skipped it took it away later, and brought it back.
  @Test func leavesOneSkippedUntilSomeonePutsItBack() {
    var entry = Self.record(
      [
        .deleted: .bool(true), .deletedBy: .id(Person.owner.id), .skipped: .bool(true),
        .scheduled: .integer(0),
      ],
      Self.clock(5)
    )
    for (minute, isGone) in [(6, true), (7, false)] {
      let written: [FieldName: FieldValue] = [
        .deleted: .bool(isGone), .takenBack: .bool(true),
      ]
      entry.merge(written.mapValues { SyncField($0, clock: Self.clock(minute, .seconds)) })
      #expect(entry.isSkipped)
      #expect(!entry.isTakenBack)
      #expect(entry.deleter == .owner)
    }
    entry.merge([.timesPutBack: SyncField(.integer(1), clock: Self.clock(6))])
    #expect(!entry.isDeleted)
  }

  @Test func bringsBackOneTakenAwayThatSomeoneChanged() {
    let made: [FieldName: FieldValue] = [.title: .string("Bathroom"), .position: .string("5")]
    var entry = Self.record(made, .making(at: time(0), on: Install.owners.id))
    #expect(entry.isAsMade)
    let gone: [FieldName: FieldValue] = [.deleted: .bool(true), .takenBack: .bool(true)]
    entry.merge(gone.mapValues { SyncField($0, clock: Self.clock(5)) })
    #expect(entry.isDeleted)
    #expect(entry.isTakenBack)

    // A drag, or hiding it with the others, changes nothing of what it is.
    entry.merge([
      .position: SyncField(.string("7"), clock: Self.clock(3, .seconds)),
      .markedPrivate: SyncField(.bool(true), clock: Self.clock(6)),
    ])
    #expect(entry.isTakenBack)
    entry.merge([.title: SyncField(.string("Bath"), clock: Self.clock(3, .seconds))])
    #expect(!entry.isAsMade)
    #expect(!entry.isDeleted)
    #expect(!entry.isTakenBack)

    // One that a person deleted stays so, with or without a change.
    entry.merge([.deleted: SyncField(.bool(true), clock: Self.clock(8))])
    #expect(entry.isDeleted)
    #expect(!entry.isTakenBack)
  }

  // Of what two phones made apart, the later stays, and what a person wrote stays over both.
  @Test func ranksWhatIsMadeBelowWhatPeopleWrite() {
    let (first, second) = (
      SyncClock.making(at: time(0), on: Install.seconds.id),
      SyncClock.making(at: time(9), on: Install.owners.id)
    )
    #expect(first < second)
    #expect(second < SyncClock(time: 1, counter: 0, phone: Install.owners.id))
  }

  // A template is seen by whoever may see a task with the same fields.
  @Test func hidesATemplateAsATask() {
    for isPrivate in [false, true] {
      let mine = Person.owner.marking(isPrivate).merging([.list: .id(Person.owner.id)]) { $1 }
      let template = Self.record(.template, mine)
      #expect(isCarried(template, to: .owner))
      #expect(isCarried(template, to: .second) == !isPrivate)
    }
  }

  private static func reason(_ field: String, _ value: JSONValue) -> RejectionReason? {
    let wire = WireRecord(
      type: "template",
      id: kitchen.uuidString,
      fields: [field: WireField(value: value, clock: clock(0).description)]
    )
    do throws(RejectionReason) {
      let template = try SyncRecord(pushed: wire, in: honeydo)
      try template.validate(against: nil)
      return nil
    } catch {
      return error
    }
  }

  private static func offset(_ days: Int, _ minute: JSONValue? = nil) -> JSONValue {
    var members: [String: JSONValue] = ["days": .integer(days)]
    if let minute { members["minute"] = minute }
    return .object(members)
  }

  private static func rule(_ from: String) -> JSONValue {
    .object([
      "from": .string(from), "every": .integer(3), "unit": .string("day"), "zone": .string(zone),
      "template": .string(bathroom.uuidString),
    ])
  }

  @Test(
    arguments: [
      ("start", offset(0)), ("start", .null), ("due", offset(2, .integer(1_439))),
      ("notifyAt", offset(-1, .integer(0))), ("repeats", rule("another")), ("repeats", .null),
    ] as [(String, JSONValue)]
  )
  func takes(_ field: String, _ value: JSONValue) {
    #expect(Self.reason(field, value) == nil)
  }

  // It has no dates of its own, and no rule by which it would repeat.
  @Test(
    arguments: [
      ("start", .string("2026-12-25")), ("due", .integer(5)), ("due", .object([:])),
      ("due", offset(0, .integer(1_440))), ("due", offset(0, .string("9:00"))),
      ("due", offset(100_001)), ("repeats", rule("done")), ("completedAt", .integer(5)),
    ] as [(String, JSONValue)]
  )
  func refuses(_ field: String, _ value: JSONValue) {
    #expect(Self.reason(field, value) != nil)
  }
}
