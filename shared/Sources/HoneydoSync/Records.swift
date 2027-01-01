import AppSync
import Foundation

// What Honeydo syncs: tasks and the templates of those that others schedule, through a feed for each person
// that carries only those they may see, so a private task never reaches the other person's phone.
public let honeydo = SyncDefinition(
  name: "Honeydo",
  members: Person.allCases.map(\.id),
  feeds: SyncFeeds(
    readBy: Dictionary(uniqueKeysWithValues: Person.allCases.map { ($0.id, $0.feed) })
  ) { feed, task in
    // A template says who may see it as a task does. Until the server knows whose list one is on, it can't tell.
    guard let person = task.person else { return false }
    return person.feed == feed || !task.isPrivate
  },
  types: [.task, .template]
)

extension SyncRecord {
  // Whoever assigned the task to the person whose list it is on, or nil for one of that person's own,
  // which they may have moved there themselves.
  //
  // Whoever assigns a task writes their name with its list. A list chosen later leaves the task theirs, as
  // when it leaves a project, unless its person marked it then, as by putting it into a hidden one. A later
  // name is the other person's, who hid the task while it was still on theirs, as far as their phone knew.
  // It says who assigned the task only until its person marks it.
  public var assigner: UUID? {
    guard let person, let choice = fields[.list]?.clock, let assigner = id(.assignedBy),
      assigner != person.id
    else { return nil }
    if fields[.assignedBy]?.clock == choice { return assigner }
    if let mark = fields[person.mark]?.clock, mark >= choice { return nil }
    // A build from before the marks chose the list and hid the task on it in one edit.
    return fields[.markedPrivate]?.clock == choice ? nil : assigner
  }

  // Whether a task is hidden from the person whose list it isn't on. The mark of the person whose list it
  // is on decides, whatever the other made of it while it was on theirs. One that someone assigned never
  // is, so making it private on one phone while another assigns it leaves it visible to both.
  public var isPrivate: Bool {
    guard assigner == nil, let person else { return false }
    return bool(marker == person ? .markedPrivate : person.mark)
  }

  // Whose mark `private` is, or nil when nothing tells.
  private var marker: Person? {
    guard let mark = fields[.markedPrivate]?.clock else { return nil }
    if let marker = Person.allCases.first(where: { fields[$0.mark]?.clock == mark }) {
      return marker
    }
    // A build from before the marks wrote it. It named its person, if it knew of any name, or chose their
    // list in the same edit.
    if let marker = self.person(in: .assignedBy, with: .markedPrivate) { return marker }
    return fields[.assignedBy] == nil || fields[.list]?.clock == mark ? person : nil
  }

  // The person whose list the task is on, or nil until that is known.
  fileprivate var person: Person? {
    guard let id = id(.list) else { return nil }
    return Person(id: id)
  }
}

extension Person {
  // The field that says whether this person hides a task while it is on their list.
  public var mark: FieldName {
    switch self {
    case .owner: .hiddenByOwner
    case .second: .hiddenBySecond
    }
  }

  // What this person's phone writes to hide a task on their list, or to show it again.
  public func marking(_ isPrivate: Bool) -> [FieldName: FieldValue] {
    [mark: .bool(isPrivate), .markedPrivate: .bool(isPrivate)]
  }
}

extension RecordType {
  // Something to do, on one person's list. Its ID is random, but for an entry that a template made.
  public static let task = RecordType(
    "task",
    [
      .title: .mutable(.name(SyncLimits.title)),
      .note: .mutable(.text(SyncLimits.note)),
      // The person whose list it is on.
      .list: .mutable(.member(Person.allCases.map(\.id))),
      // The person who assigned it. One that nobody did, or that names its own person, is theirs.
      .assignedBy: .mutable(.member(Person.allCases.map(\.id))),
      // The last mark that either person made, for builds from before each had one of their own.
      .markedPrivate: .mutable(.bool),
      .hiddenByOwner: .mutable(.bool),
      .hiddenBySecond: .mutable(.bool),
      // Its place in the list, whose greatest comes first, compared as text.
      .position: .mutable(.digits(SyncLimits.position)),
      // Until then, it waits apart from its list.
      .start: .mutable(.optional(.dateOrTime)),
      .due: .mutable(.optional(.dateOrTime)),
      // Whether someone put it into Someday, apart from its list, which `isSomeday` says if it still is.
      .someday: .mutable(.bool),
      // How the task repeats, or the other task that checking it off schedules, in one field, so two edits
      // can't merge into half of each.
      .repeats: .mutable(.optional(.object)),
      // The day that a repeating task's schedule gave the turn it is on, when someone moved that to
      // another. It counts only while it is as new as the date.
      .movedFrom: .mutable(.optional(.dateOrTime)),
      // The start, due date, and other time to notify that the turn would have if nobody had moved it.
      // They count only while they are as new as the date, and each only while as new as its own field.
      .usual: .mutable(.optional(.object)),
      // When a repeating task was done, and what putting it back takes.
      .history: .mutable(.object),
      // What was checked off in each of its turns.
      .itemHistory: .mutable(.object),
      // Its checklist. The least position comes first.
      .checklist: .mutable(.items(upTo: 2 * SyncLimits.checklist, itemFields)),
      // Whether it holds tasks of its own, in place of a checklist. Nothing changes that later.
      .isProject: .mutable(.bool),
      // The project that it is in, which has its own list and mark, and of which it has a copy. The least
      // position comes first there.
      .project: .mutable(.optional(.id)),
      // What was checked off of it in the latest turns done of its project.
      .turnChecks: .mutable(.object),
      // The tasks that a project had when someone deleted it, which went with it. It counts only while it is
      // from the same write as `deleted`, or as new as `skipped`.
      .deletedTasks: .mutable(.idSet),
      .photo: .mutable(.optional(.photo)),
      // When it was completed, or null while it is open. Checking off a repeating task leaves it null,
      // but an older build does not.
      .completedAt: .mutable(.optional(.integer)),
      // Who completed it or, for a repeating task, did it the last time. It counts only while it is from
      // the same write as `completedAt` or `history`, since an older build writes those alone.
      .completedBy: .mutable(.member(Person.allCases.map(\.id))),
      // Whether to notify its person at `start`, when that is a time.
      .notifyWhenStarts: .mutable(.bool),
      // Whether to notify its person at `due`, when that is a time.
      .notifyWhenDue: .mutable(.bool),
      // Another time to notify its person.
      .notifyAt: .mutable(.optional(.integer)),
      // How often to notify its person again after the last of those times, until it is done.
      .remindEvery: .mutable(.optional(.object)),
      // Whether assigning it notifies its person at once.
      .notifyNow: .mutable(.bool),
      // Whether completing it notifies whoever assigned it.
      .notifyWhenDone: .mutable(.bool),
      // When a snoozed notification repeats.
      .snoozedUntil: .mutable(.optional(.integer)),
      // One that was deleted can be put back, with everything it held.
      .deleted: .mutable(.bool),
      // Who deleted or skipped it. It counts only while it is from the same write as `deleted` or `skipped`,
      // since an older build writes `deleted` alone.
      .deletedBy: .mutable(.member(Person.allCases.map(\.id))),
      // The template that made it, or null once it is a task of its own. The task that a template was made
      // from has none.
      .template: .mutable(.optional(.id)),
      // How often it was put back, for one that schedules another task.
      .timesPutBack: .mutable(.integer),
      // What that was when it last scheduled one.
      .scheduled: .mutable(.integer),
      // Whether it is gone because someone skipped it, which counts until someone puts it back or deletes it.
      .skipped: .mutable(.bool),
      // Whether it is gone because someone put back the entry whose check-off made it. It counts only while it
      // is from the same write as `deleted`.
      .takenBack: .mutable(.bool),
    ]
  ) { record throws(RejectionReason) in
    try checkPositions(in: record.pushed)
    let repeats = record.pushed.value(.repeats)
    if repeats != .null, RepeatRule(repeats) == nil, Pick(repeats) == nil { throw .invalidValue }
    try checkRemindInterval(in: record.pushed)
    if record.pushed.integer(.movedFrom) != nil { throw .invalidValue }
    if case .object(let members) = record.pushed.value(.usual), Turn.dates(in: members) == nil {
      throw .invalidValue
    }
    if let history = record.pushed.fields[.history], History(history.value) == nil {
      throw .invalidValue
    }
    if record.pushed.itemHistory == nil { throw .invalidValue }
    if TurnChecks(record.pushed.value(.turnChecks)) == nil { throw .invalidValue }
  }

  // What each item of a checklist holds.
  static let itemFields: [FieldName: FieldKind] = [
    .text: .name(SyncLimits.item), .done: .bool, .position: .digits(SyncLimits.position),
  ]

  static func checkRemindInterval(in record: SyncRecord) throws(RejectionReason) {
    let interval = record.value(.remindEvery)
    if interval != .null, RemindInterval(interval) == nil { throw .invalidValue }
  }

  // Throws for a place that would leave none between it and the same one with a 0 after it.
  static func checkPositions(in record: SyncRecord) throws(RejectionReason) {
    let positions =
      [record.string(.position)]
      + record.items(.checklist).values.map { $0.string(.position) }
    if positions.contains(where: { $0.hasSuffix("0") }) { throw .outsideLimits }
  }
}

extension FieldName {
  public static let title: FieldName = "title"
  public static let note: FieldName = "note"
  public static let list: FieldName = "list"
  public static let assignedBy: FieldName = "assignedBy"
  // What someone chose, which an assigned task ignores: `isPrivate` tells whether it is hidden.
  public static let markedPrivate: FieldName = "private"
  public static let hiddenByOwner: FieldName = "hiddenByOwner"
  public static let hiddenBySecond: FieldName = "hiddenBySecond"
  public static let position: FieldName = "position"
  public static let start: FieldName = "start"
  public static let due: FieldName = "due"
  public static let someday: FieldName = "someday"
  public static let repeats: FieldName = "repeats"
  public static let movedFrom: FieldName = "movedFrom"
  public static let usual: FieldName = "usual"
  public static let history: FieldName = "history"
  public static let itemHistory: FieldName = "itemHistory"
  public static let checklist: FieldName = "checklist"
  // An item's own fields, beside its position.
  public static let text: FieldName = "text"
  public static let done: FieldName = "done"
  public static let isProject: FieldName = "isProject"
  public static let project: FieldName = "project"
  public static let turnChecks: FieldName = "turnChecks"
  public static let deletedTasks: FieldName = "deletedTasks"
  public static let photo: FieldName = "photo"
  public static let completedAt: FieldName = "completedAt"
  public static let completedBy: FieldName = "completedBy"
  public static let notifyWhenStarts: FieldName = "notifyWhenStarts"
  public static let notifyWhenDue: FieldName = "notifyWhenDue"
  public static let notifyAt: FieldName = "notifyAt"
  public static let remindEvery: FieldName = "remindEvery"
  public static let notifyNow: FieldName = "notifyNow"
  public static let notifyWhenDone: FieldName = "notifyWhenDone"
  public static let snoozedUntil: FieldName = "snoozedUntil"
  public static let deletedBy: FieldName = "deletedBy"
  public static let template: FieldName = "template"
  public static let timesPutBack: FieldName = "timesPutBack"
  public static let scheduled: FieldName = "scheduled"
  public static let skipped: FieldName = "skipped"
  public static let takenBack: FieldName = "takenBack"
}
