import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync
import Observation

// Both people's lists, of which one shows at a time: the person's own, which they arrange and
// complete, or the other person's.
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

    fileprivate init(for viewer: Person, in db: Database) throws {
      own = try TaskList.fetch(of: viewer, in: db)
      other = try TaskList.fetch(of: viewer.other, in: db)
    }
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
  // Who uses this phone.
  private let viewer: Person
  private let household: Household
  @ObservationIgnored private var observation: AnyDatabaseCancellable?
  @ObservationIgnored private var isDragging = false
  // What changed while the person was dragging a task, which waits until they let go.
  @ObservationIgnored private var waiting: Lists?

  public init(household: Household, viewer: Person) {
    self.household = household
    self.viewer = viewer
    person = viewer
  }

  // Starts showing the lists, once.
  public func start() {
    guard observation == nil else { return }
    observation = household.store.observe(
      { [viewer] db in try Lists(for: viewer, in: db) },
      onError: { [weak self] error in self?.failure = error.localizedDescription },
      onChange: { [weak self] lists in self?.update(lists) }
    )
  }

  private func update(_ lists: Lists) {
    guard !isDragging else {
      waiting = lists
      return
    }
    show(lists)
  }

  // Shows the lists, and closes a task that is open to read once it is gone, as when its person made
  // it private.
  private func show(_ lists: Lists) {
    state = .shown(lists)
    if readTask == nil { reading = nil }
  }

  // Whose lists the control at the top offers, the person's own first.
  public var choices: [PersonChoice] { household.listChoices(for: viewer) }

  // Whose the other list is, such as "Sam's".
  public var otherLabel: String { household.listLabel(viewer.other, for: viewer) }

  public var showsOwnList: Bool { person == viewer }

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

  public func access(to task: TaskItem) -> TaskItem.Access { task.access(for: viewer) }

  // Opens the form for a new task, which starts on the list that shows.
  public func add() { openForm(for: nil, on: person) }

  // Opens a task to edit, or to read when that is all the person may do.
  public func open(_ task: TaskItem) {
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

  // Deletes a task, or withdraws one the person assigned.
  public func delete(_ task: TaskItem) {
    perform { try household.delete(task.id) }
  }

  // Whether any open task on the list that shows has a due date to sort by.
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

  public func isOverdue(_ task: TaskItem) -> Bool {
    guard !task.isCompleted, let due = task.due else { return false }
    return due.isOverdue(at: household.now, in: household.calendar)
  }

  // When a task is due, as of now, or nil when it has no due date.
  public func due(_ task: TaskItem) -> String? {
    task.due?.text(at: household.now, in: household.calendar)
  }

  // Who assigned a task, or nil for one that its person added.
  public func assigner(of task: TaskItem) -> String? {
    guard let assigner = task.assignedBy else { return nil }
    return assigner == viewer ? "you" : household.names[assigner]
  }

  // Makes a change and shows it at once, before the observation tells of it, so a dragged task never
  // goes back to where it was for a moment.
  private func perform(_ change: () throws -> Void) {
    do {
      try change()
      show(try household.store.read { [viewer] db in try Lists(for: viewer, in: db) })
    } catch {
      failure = error.localizedDescription
    }
  }
}

extension Household {
  // What someone's controls call a list.
  func listLabel(_ person: Person, for viewer: Person) -> String {
    person == viewer ? "Mine" : "\(names[person])'s"
  }

  // The two lists for someone's controls, their own first.
  func listChoices(for viewer: Person) -> [PersonChoice] {
    [viewer, viewer.other].map { PersonChoice(person: $0, label: listLabel($0, for: viewer)) }
  }
}
