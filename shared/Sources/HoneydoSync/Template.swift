import AppSync
import Foundation

extension RecordType {
  // What each entry of a task that another one schedules is made from. Its ID follows from the task that it
  // was made from. It is a type of its own so that a build from before templates shows none as a task.
  public static let template = RecordType(
    "template",
    [
      .title: .mutable(.name(SyncLimits.title)),
      .note: .mutable(.text(SyncLimits.note)),
      // Whose list its entries go on, and who assigns them, or nobody. These and the marks say who may see
      // the template too, as they do for a task.
      .list: .mutable(.member(Person.allCases.map(\.id))),
      .assignedBy: .mutable(.member(Person.allCases.map(\.id))),
      .markedPrivate: .mutable(.bool),
      .hiddenByOwner: .mutable(.bool),
      .hiddenBySecond: .mutable(.bool),
      // The place of a project's task among the others.
      .position: .mutable(.digits(SyncLimits.position)),
      // Each an `Offset` from the day that the wait ends.
      .start: .mutable(.optional(.object)),
      .due: .mutable(.optional(.object)),
      .notifyAt: .mutable(.optional(.object)),
      // A `RemindInterval`, as a task's.
      .remindEvery: .mutable(.optional(.object)),
      // What checking an entry of it off schedules, when it is made.
      .repeats: .mutable(.optional(.object)),
      .checklist: .mutable(.items(upTo: 2 * SyncLimits.checklist, itemFields)),
      .isProject: .mutable(.bool),
      // The project's template that it is in.
      .project: .mutable(.optional(.id)),
      .photo: .mutable(.optional(.photo)),
      .notifyWhenStarts: .mutable(.bool),
      .notifyWhenDue: .mutable(.bool),
      .notifyWhenDone: .mutable(.bool),
      // Only a project's task can be deleted, and put back.
      .deleted: .mutable(.bool),
      .deletedBy: .mutable(.member(Person.allCases.map(\.id))),
    ]
  ) { record throws(RejectionReason) in
    try checkPositions(in: record.pushed)
    try checkRemindInterval(in: record.pushed)
    for field in Turn.dates where record.pushed.value(field) != .null {
      if Offset(record.pushed.value(field)) == nil { throw .invalidValue }
    }
    // It doesn't repeat by itself, since each check-off would start another repeat that never ends.
    if record.pushed.value(.repeats) != .null, Pick(record.pushed.value(.repeats)) == nil {
      throw .invalidValue
    }
  }
}

// A date of a template, counted from the day that the wait for its next entry ends.
public struct Offset: Hashable, Sendable {
  // How many days after that day, which for a time to notify can be before it.
  public var days: Int
  // The minute of the day, or nil for a date without a time.
  public var minute: Int?

  static let limits = -100_000...100_000
  static let minutes = 0..<24 * 60

  public init(days: Int, minute: Int? = nil) {
    self.days = days
    self.minute = minute
  }

  // How far a date is from a day, by its clock time.
  public init(_ due: Due, from day: Day, in calendar: Calendar) {
    days = due.day(in: calendar).days(after: day)
    guard due.isTime else { return }
    let parts = calendar.dateComponents([.hour, .minute], from: due.date(in: calendar))
    minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
  }

  // The date this far from a day.
  public func due(from day: Day, in calendar: Calendar) -> Due {
    let day = day.adding(days: days)
    guard let minute else { return .day(day) }
    let parts = DateComponents(
      year: day.year,
      month: day.month,
      day: day.day,
      hour: minute / 60,
      minute: minute % 60
    )
    guard let date = calendar.date(from: parts) else {
      preconditionFailure("The calendar has no \(day.text)")
    }
    return Due(at: date)
  }

  // What a template's field holds, or nil for no date and for what isn't one.
  public init?(_ value: FieldValue) {
    guard case .object(let members) = value, case .integer(let days)? = members["days"],
      Self.limits.contains(days)
    else { return nil }
    self.days = days
    switch members["minute"] {
    case nil: break
    case .integer(let minute) where Self.minutes.contains(minute): self.minute = minute
    default: return nil
    }
  }

  public var value: FieldValue {
    var members: [String: JSONValue] = ["days": .integer(days)]
    if let minute { members["minute"] = .integer(minute) }
    return .object(members)
  }
}

// The dates of a template, of which it always has a start or a due date.
public struct TemplateDates: Hashable, Sendable {
  // Its entries start on the day that the wait ends, or with no start are due then.
  public let start: Offset?
  public let due: Offset?
  public let notifyAt: Offset?

  public init(start: Offset?, due: Offset?, notifyAt: Offset?) {
    self.start = start.map { Offset(days: 0, minute: $0.minute) }
    if start == nil, let due {
      self.due = Offset(days: 0, minute: due.minute)
    } else {
      self.due = due.map { Offset(days: max(0, $0.days), minute: $0.minute) }
    }
    self.notifyAt = notifyAt
  }

  // Those of a task on this turn. One without either date starts on the day, which is also that of its other
  // time to notify.
  public init(_ turn: Turn, in calendar: Calendar) {
    let (date, reminder) = (turn.start ?? turn.due, turn.notifyAt.map(Due.time))
    guard let day = (date ?? reminder)?.day(in: calendar) else {
      self.init(start: Offset(days: 0), due: nil, notifyAt: nil)
      return
    }
    func offset(_ due: Due?) -> Offset? { due.map { Offset($0, from: day, in: calendar) } }
    self.init(
      start: date == nil ? Offset(days: 0) : offset(turn.start),
      due: offset(turn.due),
      notifyAt: offset(reminder)
    )
  }

  // The dates of an entry whose wait ends on a day.
  public func turn(on day: Day, in calendar: Calendar) -> Turn {
    Turn(
      start: start?.due(from: day, in: calendar),
      due: due?.due(from: day, in: calendar),
      notifyAt: notifyAt?.due(from: day, in: calendar).time
    )
  }

  public var values: [FieldName: FieldValue] {
    [.start: start, .due: due, .notifyAt: notifyAt].mapValues { $0?.value ?? .null }
  }
}

extension SyncRecord {
  public var isTemplate: Bool { type == .template }

  // A template's dates. Edits on two phones can merge into one with neither a start nor a due date, whose
  // entries then start on the day that the wait ends.
  public var templateDates: TemplateDates {
    let (start, due) = (Offset(value(.start)), Offset(value(.due)))
    return TemplateDates(
      start: start ?? (due == nil ? Offset(days: 0) : nil),
      due: due,
      notifyAt: Offset(value(.notifyAt))
    )
  }

  // The template that a task's entries are made from, whether or not there is one yet: the one that made
  // this, or for a task that none did, the one made from it. A task that was cut from its template gets
  // another, which tells nothing of the first.
  public var templateID: UUID {
    guard let link = fields[.template] else { return RecordID.derived(key: "template:\(id)") }
    if case .id(let template) = link.value { return template }
    return RecordID.derived(key: "template:\(id):\(link.clock)")
  }

  // How often it was put back, by which each check-off's new entry gets an ID of its own.
  public var timesPutBack: Int { integer(.timesPutBack) ?? 0 }

  // The entry that checking this one off makes, or skipping it, on whichever phone someone does.
  public var nextEntryID: UUID { Self.nextEntryID(after: id, timesPutBack: timesPutBack) }

  // The same for a task by its ID, once it was put back so often.
  public static func nextEntryID(after task: UUID, timesPutBack: Int) -> UUID {
    RecordID.derived(key: "entry:\(task):\(timesPutBack)")
  }

  // The copy of a project's task in a project or template that was made from it.
  public func copyID(of task: UUID) -> UUID { RecordID.derived(key: "copy:\(id):\(task)") }

  // Whether nobody has changed what a template made since it did, other than its place and who may see it.
  public var isAsMade: Bool {
    let others: Set<FieldName> = [
      .position, .template, .assignedBy, .markedPrivate, .hiddenByOwner, .hiddenBySecond,
      .deleted, .deletedBy, .deletedTasks, .skipped, .takenBack,
    ]
    return fields.allSatisfy { others.contains($0.key) || $0.value.clock.isOfMaking }
  }
}

// What became of a record that has `deleted`.
extension SyncRecord {
  // Whether it is gone from its list, which it isn't once someone checked off an entry that was skipped on
  // another phone, or changed one that putting another back was to take away.
  public var isDeleted: Bool {
    if isMarkedSkipped { return integer(.completedAt) == nil }
    return deleted && (!isWithDeletion(.takenBack) || isAsMade)
  }

  // Whether someone skipped it, rather than deleted it.
  public var isSkipped: Bool { isDeleted && isMarkedSkipped }

  // Whether putting back the entry that made it took it away, which leaves nothing to put back.
  public var isTakenBack: Bool { isDeleted && !isMarkedSkipped && isWithDeletion(.takenBack) }

  // Until someone puts it back or deletes it, which writes one of these two. A phone that hadn't heard that it was
  // skipped can have written `deleted` later without them, as it took the entry away or brought it back.
  private var isMarkedSkipped: Bool {
    isWithDeletion(.skipped)
      || fields[.deleted] != nil && bool(.skipped)
        && isAsNew(.skipped, as: [.timesPutBack, .deletedBy])
  }

  // Whether a field is set, and by the same write as `deleted`.
  private func isWithDeletion(_ field: FieldName) -> Bool {
    bool(field) && fields[field]?.clock == fields[.deleted]?.clock
  }
}

extension SyncClock {
  // The clock of what a phone makes from what it holds, at a time: below everything that a person writes,
  // and above what was made the same way before.
  public static func making(at time: Int, on phone: UUID) -> SyncClock {
    SyncClock(time: 0, counter: time, phone: phone)
  }

  // The clock of what a phone writes to outlast every such making of a record, which loses to whatever a person
  // does to it.
  public static func afterMaking(on phone: UUID) -> SyncClock {
    SyncClock(time: 1, counter: 0, phone: phone)
  }

  // Whether it stamps what nobody wrote.
  public var isOfMaking: Bool { time == 0 }

  // When what it stamps was written or made, in milliseconds since the Unix epoch.
  public var madeAt: Int { isOfMaking ? counter : time }
}
