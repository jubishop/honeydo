import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync
import Observation

// Both people's lists, of which one shows at a time. Whoever uses the phone may do anything to a task
// on either. One that is still to start comes onto its list once it does, and one that was deleted
// leaves for good once nobody can put it back.
@MainActor
@Observable
public final class ListModel {
  public enum State: Equatable {
    case loading
    case shown(Lists)
  }

  public struct Lists: Equatable, Sendable {
    fileprivate let own: TaskList
    fileprivate let other: TaskList
    fileprivate let chains: Chains

    fileprivate init(for person: Person, of household: Household, in db: Database) throws {
      let lists = try household.lists(in: db)
      own = lists[person]
      other = lists[person.other]
      chains = lists.chains
    }

    // When the time alone next changes either list: a task starts, the next turn of one that nobody did
    // comes, a deleted one goes for good, or a new day has a template wait longer. Nil when none waits to.
    fileprivate func nextChange(at now: Date, in calendar: Calendar) -> Date? {
      let starts = [own, other].compactMap { $0.upcoming.first?.start?.date(in: calendar) }
      let turns = [own, other].flatMap { $0.open + $0.upcoming }.compactMap(\.nextTurn)
      let ends = [own, other].compactMap { $0.deleted.last?.end }
      let waits = [own, other].contains { !$0.templates.isEmpty }
      let days = waits ? [Day(now, in: calendar).adding(days: 1).start(in: calendar)] : []
      return (starts + turns + ends + days).min()
    }

    fileprivate func task(_ id: UUID) -> TaskItem? { own.task(id) ?? other.task(id) }

    // The projects that a task can go into, and those of templates, which take new ones of their own.
    fileprivate var projects: [TaskItem] {
      own.projects + other.projects + (own.templates + other.templates).filter(\.isProject)
    }
  }

  public private(set) var state = State.loading
  // Whose list shows.
  public var person: Person
  // The project whose tasks show in place of the list, if any, by its ID, as a navigation path.
  public var path: [UUID] = []
  // The form for a new task or one being edited, while it is open.
  public var form: TaskFormModel?
  public var failure: String?
  // The tasks whose checklists show beneath them, which no other phone hears of.
  private var unfolded: Set<UUID> = []
  private let viewer: Viewer
  private let household: Household
  private let sleeper: any SyncSleeper
  @ObservationIgnored private var observation: AnyDatabaseCancellable?
  // The wait for the time to change the lists.
  @ObservationIgnored private var waitingForChange: Task<Void, Never>?
  @ObservationIgnored private var isDragging = false
  // What changed while the person was dragging a task, which waits until they let go.
  @ObservationIgnored private var waiting: Lists?
  // The task whose notification the person tapped, which opens once the phone has it, unless they
  // open something else first.
  @ObservationIgnored private var tapped: UUID?

  // Tests set what the wait for the time to change the lists waits by.
  public init(household: Household, viewer: Viewer, sleeper: any SyncSleeper = TaskSleeper()) {
    self.household = household
    self.viewer = viewer
    self.sleeper = sleeper
    person = viewer.person
  }

  deinit { waitingForChange?.cancel() }

  // Starts showing the lists, once.
  public func start() {
    guard observation == nil else { return }
    observation = household.store.observe(
      { [viewer, household] db in try Lists(for: viewer.person, of: household, in: db) },
      onError: { [weak self] error in self?.failure = error.localizedDescription },
      onChange: { [weak self] lists in self?.update(lists) }
    )
  }

  // The time, or the phone's time zone, may have moved past a task's start, on to its next turn, or past
  // the days it can be put back, which changes nothing in the database.
  public func timeChanged() {
    do {
      update(try readLists())
    } catch {
      failure = error.localizedDescription
    }
  }

  private func readLists() throws -> Lists {
    try household.store.read { db in try Lists(for: viewer.person, of: household, in: db) }
  }

  private func update(_ lists: Lists) {
    guard !isDragging else {
      waiting = lists
      return
    }
    show(lists)
  }

  // Shows the lists. The form of an open task keeps what it opened with, except that its photo and checks
  // follow the task's.
  private func show(_ lists: Lists) {
    state = .shown(lists)
    // One that was deleted, or hidden by the other person, closes.
    if !path.allSatisfy({ lists.task($0)?.isProject == true }) { path = [] }
    form?.follow(lists.task, projects: lists.projects, chains: lists.chains)
    openTapped()
    awaitChange(lists.nextChange(at: household.now, in: household.calendar))
  }

  // Shows the lists again at this time.
  private func awaitChange(_ time: Date?) {
    waitingForChange?.cancel()
    waitingForChange = time.map { time in
      let wait = Duration.seconds(time.timeIntervalSince(household.now))
      return Task { [weak self, sleeper] in
        do {
          try await sleeper.sleep(for: wait)
        } catch {
          // Cancelled, as when the lists change.
          return
        }
        self?.timeChanged()
      }
    }
  }

  // What the title calls the list that shows.
  public var title: String { viewer.title(of: person) }

  // Both lists, as the title's menu offers them, the person's own first.
  public var titles: [PersonChoice] { viewer.titles }

  // The list that shows, or nil while it loads.
  public var list: TaskList? {
    guard case .shown(let lists) = state else { return nil }
    return person == viewer.person ? lists.own : lists.other
  }

  // Opens the task of a notification that the person tapped, on its list.
  public func open(_ id: UUID) {
    tapped = id
    openTapped()
  }

  // Opens the tapped task if the phone has it by now. A form with changes, even ones made since the
  // tap, stays open instead.
  private func openTapped() {
    guard form?.hasChanges != true else {
      tapped = nil
      return
    }
    guard let id = tapped, case .shown(let lists) = state, let task = lists.task(id) else {
      return
    }
    show(task)
  }

  // Opens a task or template on its list, in place of the form that is open.
  private func show(_ task: TaskItem) {
    form = nil
    person = task.list
    path = [task.project?.id].compactMap(\.self)
    open(task)
  }

  // The project whose tasks show, or nil while the list does.
  public var project: TaskItem? { path.last.flatMap(project) }

  // A project on either list, or nil for one that is gone.
  public func project(_ id: UUID) -> TaskItem? {
    guard case .shown(let lists) = state else { return nil }
    return lists.task(id)
  }

  // Opens the form for a new task, which starts on the list that shows, or in the project that does.
  public func add() {
    tapped = nil
    let project = project
    openForm(for: nil, on: project?.list ?? person, in: project?.id)
  }

  // Shows the tasks of a project, or opens a task to edit.
  public func open(_ task: TaskItem) {
    guard task.isProject else {
      edit(task)
      return
    }
    tapped = nil
    path = [task.id]
  }

  // Opens a task, or a project itself, to edit.
  public func edit(_ task: TaskItem) {
    tapped = nil
    openForm(for: task, on: task.list)
  }

  // A second tap can come before the first one's form shows, and changes nothing.
  private func openForm(for task: TaskItem?, on list: Person, in project: UUID? = nil) {
    guard form == nil else { return }
    var projects: [TaskItem] = []
    if case .shown(let lists) = state { projects = lists.projects }
    form = TaskFormModel(
      household: household,
      viewer: viewer,
      task: task,
      list: list,
      project: project,
      projects: projects,
      chains: chains,
      onOpen: { [weak self] in self?.showLinked($0) },
      onClose: { [weak self] in self?.form = nil }
    )
  }

  // Opens what an open form names in its place, or only closes that when it is gone by now.
  private func showLinked(_ id: UUID) {
    form = nil
    guard case .shown(let lists) = state, let task = lists.task(id) else { return }
    show(task)
  }

  public func setCompleted(_ task: TaskItem, _ completed: Bool) {
    perform { try household.setCompleted(task.id, completed) }
  }

  public func isUnfolded(_ task: TaskItem) -> Bool { unfolded.contains(task.id) }

  // Shows a task's checklist beneath it, or hides it again.
  public func toggleChecklist(of task: TaskItem) { unfolded.formSymmetricDifference([task.id]) }

  public func setChecked(_ item: ChecklistItem, of task: TaskItem, _ checked: Bool) {
    perform { try household.setChecked(item.id, of: task.id, checked) }
  }

  // Goes on to a task's next turn without doing the one that was asked about.
  public func skip(_ question: SkipQuestion) {
    perform { try household.skip(question) }
  }

  // What to ask before skipping a task, or nil for one with no next turn.
  public func skipQuestion(for task: TaskItem) -> SkipQuestion? {
    household.skipQuestion(for: task, in: chains)
  }

  private var chains: Chains {
    guard case .shown(let lists) = state else { return Chains() }
    return lists.chains
  }

  // Deletes a task. A repeating one goes with every turn.
  public func delete(_ task: TaskItem) {
    perform { try household.delete(task.id) }
  }

  // What to ask before deleting a task.
  public func deletion(of task: TaskItem) -> DeletionQuestion {
    household.deletion(of: task, in: chains)
  }

  // Puts a deleted task back where it was. A tap on its notification, made while it was gone, no longer
  // opens it.
  public func restore(_ task: DeletedTask) {
    tapped = nil
    perform { try household.restore(task.id) }
  }

  // Permanently deletes a deleted task.
  public func erase(_ task: DeletedTask) {
    perform { try household.erase(task.id) }
  }

  // What to ask before that.
  public func erasure(of task: DeletedTask) -> DeletionQuestion { household.erasure(of: task) }

  // How long a deleted task can still be put back, as of now.
  public func daysLeft(_ task: DeletedTask) -> String {
    let days = task.daysLeft(at: household.now)
    return days == 1 ? "1 day left" : "\(days) days left"
  }

  // Whether any task in the order of the list that shows has a due date to sort by.
  public var canSort: Bool { list?.open.contains { $0.due != nil } == true }

  public func sortByDue() {
    perform { try household.sortByDue(person) }
  }

  // Follows whether the person is dragging a task, during which nothing else changes the lists.
  public func setDragging(_ dragging: Bool) {
    guard dragging != isDragging else { return }
    isDragging = dragging
    guard !dragging, let lists = waiting else { return }
    waiting = nil
    update(lists)
  }

  // Moves one of these tasks, which are in order together on the list that shows, in its Someday, or in the
  // project that shows, as a drag reports it.
  public func moveTask(at offsets: IndexSet, to place: Int, among tasks: [TaskItem]) {
    guard let (id, next) = Move.drag(from: offsets, to: place, in: tasks.map(\.id)) else { return }
    move(id, before: next)
  }

  // Puts a task into Someday, or takes it out onto its list.
  public func setSomeday(_ task: TaskItem, _ isSomeday: Bool) {
    perform { try household.setSomeday(task.id, isSomeday) }
  }

  // Moves one to just before another, or to the end for nil.
  private func move(_ id: UUID, before next: UUID?) {
    guard id != next else { return }
    setDragging(false)
    perform { try household.move(id, before: next) }
  }

  // The ways an open task on the list that shows or in its Someday, or one in the project that shows, can move
  // from where it is.
  public func moves(of task: TaskItem) -> [Move] { Move.all(of: task.id, in: order(of: task)) }

  public func move(_ task: TaskItem, _ move: Move) {
    let ids = order(of: task)
    guard ids.contains(task.id) else { return }
    self.move(task.id, before: move.next(for: task.id, in: ids))
  }

  // The tasks that one is in order among.
  private func order(of task: TaskItem) -> [UUID] {
    ((task.project == nil ? list?.order(of: task) : project?.tasks) ?? []).map(\.id)
  }

  // Whether a task is still to start, as of now.
  public func isWaiting(_ task: TaskItem) -> Bool {
    task.isWaiting(at: household.now, in: household.calendar)
  }

  // When a task starts or started, as of now, or nil when it has no start date.
  public func start(_ task: TaskItem) -> String? {
    task.start?.text(at: household.now, in: household.calendar)
  }

  public func isOverdue(_ task: TaskItem) -> Bool {
    guard !task.isCompleted, !task.isTemplate, let due = task.due else { return false }
    return due.isOverdue(at: household.now, in: household.calendar)
  }

  // When a task is due, as of now, or nil when it has no due date.
  public func due(_ task: TaskItem) -> String? {
    task.due?.text(at: household.now, in: household.calendar)
  }

  // When a task is due, as of now, and how many turns there are to do when that is more than one, or nil
  // for neither.
  public func dueAndCount(_ task: TaskItem) -> String? {
    let parts = [due(task), task.countLabel].compactMap(\.self)
    return parts.isEmpty ? nil : parts.joined(separator: " \u{00B7} ")
  }

  // The day a repeating task was last done, as of now, or nil when it never was.
  public func lastDone(_ task: TaskItem) -> String? {
    task.lastTime.map { time in
      Due.time(time).day(in: household.calendar).text(at: household.now, in: household.calendar)
    }
  }

  // Who assigned a task, or nil for one of its person's own.
  public func assigner(of task: TaskItem) -> String? { task.assignedBy.map(name) }

  // Who did a task the last time, or nil when that was the person whose list it is on, or is unknown.
  public func completer(of task: TaskItem) -> String? { name(task.completedBy, besides: task.list) }

  // Who deleted a task, or nil in the same cases.
  public func deleter(of task: DeletedTask) -> String? {
    name(task.deletedBy, besides: task.task.list)
  }

  private func name(_ person: Person?, besides list: Person) -> String? {
    guard let person, person != list else { return nil }
    return name(person)
  }

  // What a row calls someone.
  private func name(_ person: Person) -> String {
    person == viewer.person ? "you" : viewer.names[person]
  }

  // Makes a change and shows it at once, before the observation tells of it, so a dragged task never
  // goes back to where it was for a moment.
  private func perform(_ change: () throws -> Void) {
    do {
      try change()
      show(try readLists())
    } catch {
      failure = error.localizedDescription
    }
  }
}
