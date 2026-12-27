import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync
import Observation

// Both people's lists, of which one shows at a time: the person's own, which they arrange and
// complete, or the other person's. A task that is still to start comes onto its list once it does.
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

    fileprivate init(for person: Person, of household: Household, in db: Database) throws {
      own = try household.list(of: person, in: db)
      other = try household.list(of: person.other, in: db)
    }

    // When the time alone next changes either list: a task starts, or the next turn of one that nobody
    // did comes. Nil when neither waits to.
    fileprivate func nextChange(in calendar: Calendar) -> Date? {
      let starts = [own, other].compactMap { $0.upcoming.first?.start?.date(in: calendar) }
      let turns = [own, other].flatMap { $0.open + $0.upcoming }.compactMap(\.nextTurn)
      return (starts + turns).min()
    }

    fileprivate func task(_ id: UUID) -> TaskItem? { own.task(id) ?? other.task(id) }
  }

  // A way to move a task without dragging it, as VoiceOver offers.
  public enum Move: CaseIterable, Sendable {
    case up
    case down
    case toTop
    case toBottom
  }

  public private(set) var state = State.loading
  // Whose list shows.
  public var person: Person
  // The form for a new task or one being edited, while it is open.
  public var form: TaskFormModel?
  // The ID of the task of the other person's own that is open to read.
  public var reading: UUID?
  public var failure: String?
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

  // The time, or the phone's time zone, may have moved past a task's start or on to its next turn, which
  // changes nothing in the database.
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

  // Shows the lists, and closes a task that is open to read once it is gone, as when its person made
  // it private. The form of an open task keeps what it opened with, except that its photo follows the
  // task's.
  private func show(_ lists: Lists) {
    state = .shown(lists)
    if readTask == nil { reading = nil }
    form?.followPhoto(lists.task)
    openTapped()
    awaitChange(lists.nextChange(in: household.calendar))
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

  // Whose lists the control at the top offers, the person's own first.
  public var choices: [PersonChoice] { viewer.lists }

  // Whose the other list is, such as "Sam's".
  public var otherLabel: String { viewer.label(of: viewer.person.other) }

  public var showsOwnList: Bool { person == viewer.person }

  // The list that shows, or nil while it loads.
  public var list: TaskList? {
    guard case .shown(let lists) = state else { return nil }
    return showsOwnList ? lists.own : lists.other
  }

  // The task that is open to read.
  public var readTask: TaskItem? {
    guard let reading, case .shown(let lists) = state else { return nil }
    return lists.other.task(reading)
  }

  public func access(to task: TaskItem) -> TaskItem.Access { task.access(for: viewer.person) }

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
    form = nil
    reading = nil
    person = task.list
    open(task)
  }

  // Opens the form for a new task, which starts on the list that shows.
  public func add() {
    tapped = nil
    openForm(for: nil, on: person)
  }

  // Opens a task to edit, or to read when that is all the person may do.
  public func open(_ task: TaskItem) {
    tapped = nil
    guard access(to: task) != .read else {
      reading = task.id
      return
    }
    openForm(for: task, on: task.list)
  }

  // A second tap can come before the first one's form shows, and changes nothing.
  private func openForm(for task: TaskItem?, on list: Person) {
    guard form == nil else { return }
    form = TaskFormModel(household: household, viewer: viewer, task: task, list: list) {
      [weak self] in self?.form = nil
    }
  }

  public func setCompleted(_ task: TaskItem, _ completed: Bool) {
    perform { try household.setCompleted(task.id, completed) }
  }

  // Deletes a task, or withdraws one the person assigned. A repeating one goes with every turn.
  public func delete(_ task: TaskItem) {
    perform { try household.delete(task.id) }
  }

  // Deletes or withdraws only the turn that a repeating task is on.
  public func deleteTurn(_ task: TaskItem) {
    perform { try household.deleteTurn(task.id) }
  }

  // The day that a repeating task moves to once this turn is done or deleted, or nil for an ordinary
  // task.
  public func nextDay(of task: TaskItem) -> String? { household.nextDay(of: task) }

  // Whether any task in the list's order has a due date to sort by.
  public var canSort: Bool { showsOwnList && list?.open.contains { $0.due != nil } == true }

  public func sortByDue() {
    perform { try household.sortByDue() }
  }

  // Follows whether the person is dragging a task, during which nothing else changes the lists.
  public func setDragging(_ dragging: Bool) {
    guard dragging != isDragging else { return }
    isDragging = dragging
    guard !dragging, let lists = waiting else { return }
    waiting = nil
    update(lists)
  }

  // Moves an open task on the person's list to just before another, or to the end for nil.
  public func move(_ id: UUID, before next: UUID?) {
    guard id != next else { return }
    setDragging(false)
    perform { try household.move(id, before: next) }
  }

  // The ways an open task on the person's list can move from where it is.
  public func moves(of task: TaskItem) -> [Move] {
    guard showsOwnList, let open = list?.open,
      let index = open.firstIndex(where: { $0.id == task.id })
    else { return [] }
    return Move.allCases.filter { move in
      switch move {
      case .up, .toTop: index > 0
      case .down, .toBottom: index < open.count - 1
      }
    }
  }

  public func move(_ task: TaskItem, _ move: Move) {
    guard let ids = list?.open.map(\.id), let index = ids.firstIndex(of: task.id) else { return }
    switch move {
    case .up: self.move(task.id, before: ids[..<index].last)
    case .down: self.move(task.id, before: ids.dropFirst(index + 2).first)
    case .toTop: self.move(task.id, before: ids.first)
    case .toBottom: self.move(task.id, before: nil)
    }
  }

  // Whether a task is still to start, as of now.
  public func isWaiting(_ task: TaskItem) -> Bool {
    task.isWaiting(at: household.now, in: household.calendar)
  }

  // Whether a task's start is still to come, which it can be for a completed one that no longer waits.
  public func startsLater(_ task: TaskItem) -> Bool {
    task.start?.isAhead(of: household.now, in: household.calendar) == true
  }

  // When a task starts or started, as of now, or nil when it has no start date.
  public func start(_ task: TaskItem) -> String? {
    task.start?.text(at: household.now, in: household.calendar)
  }

  public func isOverdue(_ task: TaskItem) -> Bool {
    guard !task.isCompleted, let due = task.due else { return false }
    return due.isOverdue(at: household.now, in: household.calendar)
  }

  // When a task is due, as of now, or nil when it has no due date.
  public func due(_ task: TaskItem) -> String? {
    task.due?.text(at: household.now, in: household.calendar)
  }

  // The day a repeating task was last done, as of now, or nil when it never was.
  public func lastDone(_ task: TaskItem) -> String? {
    task.timesDone.last.map { time in
      Due.time(time).day(in: household.calendar).text(at: household.now, in: household.calendar)
    }
  }

  // How a task repeats, or nil when it doesn't.
  public func repeats(_ task: TaskItem) -> String? {
    task.repeats?.summary(of: task.turn, in: household.calendar)
  }

  // Who assigned a task, or nil for one that its person added.
  public func assigner(of task: TaskItem) -> String? {
    guard let assigner = task.assignedBy else { return nil }
    return assigner == viewer.person ? "you" : viewer.names[assigner]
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
