import AppSync
import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync

// A task as the app shows it, or a template that another task's entries are made from.
public struct TaskItem: Identifiable, Hashable, Sendable {
  // The project that a task is in.
  public struct Project: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let title: String
  }

  public let id: UUID
  // Whether it is a template, or a task in a project's. Its dates are as far from `Day.that` as an entry's are
  // from the day that its wait ends, and nothing in it is ever checked off.
  public let isTemplate: Bool
  // Whether it is a project, which holds tasks in place of a checklist.
  public let isProject: Bool
  // The tasks of a project, in the order that either person gave them. One that is done stays in its place.
  public let tasks: [TaskItem]
  // Nil for one that is on a list by itself.
  public let project: Project?
  public let title: String
  public let note: String
  // Whose list it is on.
  public let list: Person
  // Whether it waits in Someday, apart from that list, or would if it were open.
  public let isSomeday: Bool
  // Whether an open task can go there and lose nothing: no date, repeat, or time to notify, and no other task
  // that it schedules.
  public let canWaitForSomeday: Bool
  // Who assigned it to that person, or nil for one of their own.
  public let assignedBy: Person?
  // Whether it is hidden from the other person.
  public let isPrivate: Bool
  // For a repeating task, the dates of the turn it is on now.
  public let start: Due?
  public let due: Due?
  public let repeats: RepeatRule?
  // The other task that checking it off schedules, if any.
  let pick: Pick?
  // When another entry of the same task comes, or nil when none does.
  public let comesAgain: ComesAgain?
  // For a template, all that schedules it, the soonest first.
  public let schedulers: [Scheduler]
  // How many turns of a repeating task there are to do, when each one missed is.
  public let countToDo: Int
  // When a repeating task was done, in milliseconds since the Unix epoch, the latest last, or every entry of
  // one that others schedule. An ordinary task has some once it no longer repeats.
  public let timesDone: [Int]
  // The latest of those that is its own, and not another entry's.
  let lastTime: Int?
  // Whether another entry of the same task was done after it, which Completed shows in its place.
  let isSuperseded: Bool
  // How many entries of the same task are completed.
  let doneEntries: Int
  // What was checked off in each of its past turns.
  let itemHistory: ItemHistory
  // In the order that either person gave it.
  public let checklist: [ChecklistItem]
  // Nil when it has none, or when it hasn't reached this phone yet.
  public let photo: TaskPhoto?
  // Who did it the last time, or nil when that is unknown, as from an older build.
  let completedBy: Person?
  // Milliseconds since the Unix epoch, or nil while it is open.
  let completedAt: Int?
  let position: String
  // Whether to notify its person when it starts, when it is due, and at another time.
  let notifyWhenStarts: Bool
  let notifyWhenDue: Bool
  let notifyAt: Int?
  // How often to remind them again after the last of those, until it is done.
  let remindEvery: RemindInterval?
  // The day that a repeating task's schedule gave the turn it is on, when someone moved that.
  let movedFrom: Day?
  // The dates that later turns go on from in place of that one's, or empty for the same.
  let usual: [FieldName: FieldValue]
  // When each of its dates, and how it repeats, was last written.
  let datesWritten: [FieldName: SyncClock]
  // When a missed turn next makes way for another or adds to it, or nil when that takes an edit.
  let nextTurn: Date?

  public var isCompleted: Bool { completedAt != nil }

  // Whether it is one to do again that was done before, so Completed shows the last time.
  public var wasDone: Bool { repeats != nil && lastTime != nil }

  // Whether another turn comes after the one it is on, or another task's entry, to which someone can skip.
  public var hasNext: Bool { (repeats != nil || pick != nil) && !isCompleted && !isTemplate }

  // Whether it comes again, by itself or because something schedules it.
  public var showsRepeat: Bool { repeats != nil || comesAgain != nil }

  // Whether it is a completed entry of a task that others schedule.
  public var isDoneEntry: Bool { isCompleted && doneEntries > 0 }

  // How many times a repeating task was done, or nil when it never was.
  var timesDoneLabel: String? {
    switch timesDone.count {
    case 0: nil
    case 1: "Done 1 time"
    default: "Done \(timesDone.count) times"
    }
  }

  // How many turns there are to do, when that is more than one.
  public var countLabel: String? { countToDo > 1 ? "\(countToDo) to do" : nil }

  // How many of its items are checked off, such as "2 of 5", or nil without a checklist, or for a template,
  // where nothing is.
  public var checklistLabel: String? {
    guard !checklist.isEmpty, !isTemplate else { return nil }
    return "\(checklist.count(where: \.isChecked)) of \(checklist.count)"
  }

  // The same of a project's tasks.
  public var tasksLabel: String? {
    guard !tasks.isEmpty, !isTemplate else { return nil }
    return "\(tasks.count(where: \.isCompleted)) of \(tasks.count)"
  }

  var turn: Turn {
    Turn(start: start, due: due, notifyAt: notifyAt, movedFrom: movedFrom, usual: usual)
  }

  // Whether it is still to start, and so waits apart from its list.
  func isWaiting(at now: Date, in calendar: Calendar) -> Bool {
    !isCompleted && start?.isAhead(of: now, in: calendar) == true
  }

  // The task that a record holds, or nil for one that was deleted or that the phone doesn't have all of
  // yet, such as one whose title is still to come. `photos` are the addresses of those it holds, and
  // `relations` what other tasks and templates say of it.
  init?(
    _ held: HeldTask,
    holding photos: Set<String>,
    at now: Date,
    in calendar: Calendar,
    among relations: Relations = Relations()
  ) {
    let (record, project) = (held.record, held.project)
    guard !record.isDeleted, record.fields[.title] != nil, let list = held.list else { return nil }
    id = record.id
    isTemplate = record.isTemplate
    isProject = record.isProject
    tasks = held.tasks.compactMap { task in
      TaskItem(HeldTask(task, in: record), holding: photos, at: now, in: calendar)
    }
    self.project = project.map { Project(id: $0.id, title: $0.string(.title)) }
    title = record.string(.title)
    note = record.string(.note)
    self.list = list
    // Until a phone settles it, a task of a project that moved still names who assigned it on the last list.
    let mover = record.id(.list) == list.id ? record : project ?? record
    assignedBy = mover.assigner.flatMap(Person.init(id:))
    isPrivate = (project ?? record).isPrivate
    let (written, rule) = (record.writtenTurn, record.repeats)
    var turn = rule?.current(written, at: now) ?? written
    if record.isTemplate {
      turn = record.projectID == nil ? record.templateDates.turn(on: .that, in: calendar) : Turn()
    }
    (start, due, notifyAt) = (turn.start, turn.due, turn.notifyAt)
    (movedFrom, usual) = (turn.movedFrom, turn.usual)
    repeats = rule
    isSomeday = record.isSomeday
    canWaitForSomeday =
      !record.isTemplate && project == nil && record.integer(.completedAt) == nil
      && !record.isSomeday
      && !record.isTimed
    (pick, comesAgain) = (relations.pick, relations.comesAgain)
    schedulers = relations.schedulers
    countToDo = rule?.countToDo(from: written, at: now) ?? 1
    nextTurn = rule?.nextChange(from: written, after: now)
    itemHistory = relations.history?.items ?? held.itemHistory(at: now) ?? ItemHistory()
    checklist = held.checklist(at: now)
    let address = record.string(.photo)
    photo = photos.contains(address) ? .held(address) : nil
    completedAt = held.completedAt(at: now)
    completedBy = record.completer
    let done = record.history.done
    timesDone =
      relations.history?.times
      ?? (rule == nil && done.isEmpty ? [] : done + [completedAt].compactMap(\.self))
    lastTime = completedAt ?? done.last
    (isSuperseded, doneEntries) = (relations.isSuperseded, relations.doneEntries)
    position = record.string(.position)
    notifyWhenStarts = record.bool(.notifyWhenStarts)
    notifyWhenDue = record.bool(.notifyWhenDue)
    remindEvery = record.remindInterval
    datesWritten = record.fields.filter { SyncRecord.dating.contains($0.key) }
      .mapValues(\.clock)
  }
}

// A task that someone deleted, for as long as either person can put it back.
public struct DeletedTask: Identifiable, Hashable, Sendable {
  static let days = Deletion.days
  private static let day: TimeInterval = 86_400

  // As it is once it is put back.
  let task: TaskItem
  // Who deleted it, or nil when that is unknown, as from an older build.
  let deletedBy: Person?
  // Whether they skipped it, on to the entry that comes next.
  public let isSkipped: Bool
  // The write that did.
  let deletion: SyncClock
  // How many tasks went with it, for a project.
  let tasksAlong: Int
  // How many other times that it was done went with it.
  var timesAlong = 0

  public var id: UUID { task.id }
  public var title: String { task.title }
  public var isPrivate: Bool { task.isPrivate }

  // The project that it goes back into.
  public var project: String? { task.project?.title }

  // When it goes for good.
  var end: Date { Date(milliseconds: deletion.time) + Double(Self.days) * Self.day }

  // How many days are left until then, the one under way included. The phone that deleted it can be
  // ahead of this one.
  func daysLeft(at now: Date) -> Int {
    min(Self.days, Int((end.timeIntervalSince(now) / Self.day).rounded(.up)))
  }

  // Whether a record is of a task that was deleted, and that someone can still put back. One that went as
  // the entry before it was put back comes only with another check-off of that, and nothing brings back a
  // task that a project's template had before that was made anew.
  static func canRestore(_ record: SyncRecord, in project: SyncRecord?, at now: Date) -> Bool {
    guard let end = record.canRestoreUntil, !record.isTakenBack,
      let deletion = record.fields[.deleted]?.clock
    else { return false }
    if let made = project?.fields[.isProject]?.clock, deletion <= made { return false }
    return end > now.milliseconds
  }

  // The task that a record holds, or nil for one that isn't deleted, that nobody can put back any more, or
  // that the phone doesn't have all of.
  init?(_ held: HeldTask, holding photos: Set<String>, at now: Date, in calendar: Calendar) {
    let record = held.record
    guard Self.canRestore(record, in: held.project, at: now),
      let deletion = record.fields[.deleted]?.clock
    else {
      return nil
    }
    let restored = HeldTask(record.undeleted, in: held.project)
    guard let task = TaskItem(restored, holding: photos, at: now, in: calendar) else { return nil }
    self.task = task
    self.deletion = deletion
    tasksAlong = held.goneTasks.count { $0.wentWith(record) }
    isSkipped = held.record.isSkipped
    deletedBy = held.record.deleter
  }
}

// One person's list, as of some time.
public struct TaskList: Equatable, Sendable {
  // The open tasks that have started or have no start date, in the order that either person gave them.
  public let open: [TaskItem]
  // The open tasks that are still to start, the soonest first.
  public let upcoming: [TaskItem]
  // The open tasks that nobody has a plan for yet, in an order of their own, which either person gives them too.
  public let someday: [TaskItem]
  // The upcoming tasks, with the templates that wait among them, each by the soonest day that it could come.
  public let upcomingRows: [UpcomingRow]
  // The templates that last, each once.
  let templates: [TaskItem]
  // The latest done first. A repeating task that was done is here for its last time, as well as in the
  // group that its next turn is in, and of the entries of one task, only the last one done.
  public let completed: [TaskItem]
  // The entries done before those.
  private let earlier: [TaskItem]
  // Those that can still be put back, the latest deleted first.
  public let deleted: [DeletedTask]

  init(
    _ tasks: [TaskItem],
    templates: [UpcomingTemplate],
    deleted: [DeletedTask],
    at now: Date,
    in calendar: Calendar
  ) {
    let ordered = tasks.filter { !$0.isCompleted }
      .sorted { ($0.position, $0.id.uuidString) > ($1.position, $1.id.uuidString) }
    open = ordered.filter { !$0.isSomeday && !$0.isWaiting(at: now, in: calendar) }
    someday = ordered.filter(\.isSomeday)
    // Those that start together keep the order they will have on the list.
    upcoming = ordered.filter { $0.isWaiting(at: now, in: calendar) }
      .compactMap { task in task.start.map { (task: task, start: $0.date(in: calendar)) } }
      .sorted { $0.start < $1.start }
      .map(\.task)
    upcomingRows = UpcomingRow.merging(upcoming, templates, in: calendar)
    var found: Set<UUID> = []
    self.templates = templates.map(\.template).filter { found.insert($0.id).inserted }
    let done = tasks.filter { $0.isCompleted || $0.wasDone }
    earlier = done.filter { $0.isSuperseded && $0.isCompleted }
    completed = done.filter { !$0.isSuperseded }
      .compactMap { task in task.lastTime.map { (task: task, time: $0) } }
      .sorted { ($0.time, $0.task.id.uuidString) > ($1.time, $1.task.id.uuidString) }
      .map(\.task)
    self.deleted = deleted.sorted { $0.deletion > $1.deletion }
  }

  public var isEmpty: Bool {
    open.isEmpty && upcomingRows.isEmpty && someday.isEmpty && completed.isEmpty
      && deleted.isEmpty
  }

  // Every task and template on it that isn't deleted, whichever group shows it, and those in its projects. A
  // repeating one can be here twice.
  var all: [TaskItem] {
    (open + upcoming + someday + completed + earlier + templates).flatMap { [$0] + $0.tasks }
  }

  // The projects on it that are still to do, as its open tasks and then the rest are in order.
  var projects: [TaskItem] { (open + upcoming + someday).filter(\.isProject) }

  // The group that an open task is in order in, which one in Someday has apart from the rest.
  func order(of task: TaskItem) -> [TaskItem] { task.isSomeday ? someday : open }

  func task(_ id: UUID) -> TaskItem? { all.first { $0.id == id } }
}

// Both people's lists.
struct TaskLists: Equatable, Sendable {
  let owner: TaskList
  let second: TaskList
  // Which of their tasks schedule which others.
  let chains: Chains

  subscript(_ person: Person) -> TaskList {
    switch person {
    case .owner: owner
    case .second: second
    }
  }
}

extension Household {
  // Both people's lists as this phone holds them now, which leaves out the other person's private tasks.
  func lists(in db: Database) throws -> TaskLists {
    let now = now
    var (tasks, deleted) = ([TaskItem](), [DeletedTask]())
    let photos = try HeldPhotos.addresses(db)
    let (held, heldTemplates) = (try heldTasks(in: db), try heldTemplates(in: db))
    let chains = Chains(entries: held, templates: heldTemplates)
    let arrivals = chains.arrivals(at: now, in: calendar)
    let relations = relations(in: chains, arrivals)
    func item(_ held: HeldTask) -> TaskItem? {
      TaskItem(
        held,
        holding: photos,
        at: now,
        in: calendar,
        among: held.project == nil ? relations[held.id, default: .init()] : .init()
      )
    }
    for held in held {
      if let task = item(held) { tasks.append(task) }
      if let task = DeletedTask(held, holding: photos, at: now, in: calendar) {
        deleted.append(task)
      }
    }
    // The completed entries of a task that were deleted together come back together.
    deleted = Self.together(deleted, in: chains)
    let lasting = Set(arrivals.map(\.template))
    for held in heldTemplates where held.project.map({ lasting.contains($0.id) }) ?? false {
      if let task = DeletedTask(held, holding: photos, at: now, in: calendar) {
        deleted.append(task)
      }
    }
    let items = Dictionary(
      uniqueKeysWithValues: chains.templates.values.compactMap(item).map { ($0.id, $0) }
    )
    // Rows that would read the same show once.
    var found: Set<[String]> = []
    let templates = arrivals.compactMap { arrival -> UpcomingTemplate? in
      guard let template = items[arrival.template], let wait = chains.wait(of: arrival),
        found.insert([arrival.template.uuidString, wait.label]).inserted
      else { return nil }
      return UpcomingTemplate(
        template: template,
        wait: wait,
        source: arrival.source,
        day: arrival.day
      )
    }
    func list(of person: Person) -> TaskList {
      TaskList(
        tasks.filter { $0.list == person },
        templates: templates.filter { $0.template.list == person },
        deleted: deleted.filter { $0.task.list == person },
        at: now,
        in: calendar
      )
    }
    return TaskLists(owner: list(of: .owner), second: list(of: .second), chains: chains)
  }

  // One person's.
  func list(of person: Person, in db: Database) throws -> TaskList { try lists(in: db)[person] }
}
