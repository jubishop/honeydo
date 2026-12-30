import AppSync
import Foundation
import HoneydoSync

// How long after another one an entry comes.
public struct Wait: Hashable, Sendable {
  // Such as "3 days after Clean the kitchen".
  let time: String
  // Whether it is only due then, and so on its list from the check-off on.
  let isDue: Bool

  // Such as "3 days after Clean the kitchen" or "Due 3 days after Clean the kitchen".
  public var label: String { isDue ? "Due \(time)" : time }

  // Such as "Starts 3 days after Clean the kitchen".
  public var fullLabel: String { isDue ? label : "Starts \(time)" }
}

// What the entries of one task, and what schedules them, have to do with each other.
extension TaskItem {
  // When another entry of the same task comes.
  public struct ComesAgain: Hashable, Sendable {
    // The template that it is made from.
    public let template: UUID
    // The soonest that it does.
    public let wait: Wait
  }

  // An entry or template that schedules a template.
  public struct Scheduler: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let wait: Wait
    public let isTemplate: Bool
  }

  // What other records say of a task or template.
  struct Relations {
    var pick: Pick?
    var comesAgain: ComesAgain?
    var schedulers: [Scheduler] = []
    // When every entry of the same task was done, and what was checked off, or nil for what its own record
    // says.
    var history: (times: [Int], items: ItemHistory)?
    var isSuperseded = false
    var doneEntries = 0
  }
}

// A template in Upcoming, for one of the ways that its next entry can come.
public struct UpcomingTemplate: Hashable, Sendable {
  public let template: TaskItem
  public let wait: Wait
  // The entry or template that schedules it.
  let source: UUID
  let day: Day
}

// What waits in Upcoming.
public enum UpcomingRow: Identifiable, Hashable, Sendable {
  case task(TaskItem)
  case template(UpcomingTemplate)

  public enum ID: Hashable, Sendable {
    case task(UUID)
    case template(UUID, after: UUID)
  }

  public var id: ID {
    switch self {
    case .task(let task): .task(task.id)
    case .template(let row): .template(row.template.id, after: row.source)
    }
  }

  // Both in the order that they come, each already in its own. On one day, the tasks come first.
  static func merging(
    _ tasks: [TaskItem],
    _ templates: [UpcomingTemplate],
    in calendar: Calendar
  ) -> [UpcomingRow] {
    var rest = tasks[...]
    var rows: [UpcomingRow] = []
    for template in templates {
      let sooner = rest.prefix { task in
        task.start.map { $0.day(in: calendar) <= template.day } ?? true
      }
      rows += sooner.map(UpcomingRow.task) + [.template(template)]
      rest = rest.dropFirst(sooner.count)
    }
    return rows + rest.map(UpcomingRow.task)
  }
}

extension Day {
  // Stands for the day that the wait for a template's next entry ends, from which its form counts dates.
  static let that: Day = {
    guard let day = Day("2001-01-01") else { preconditionFailure("The calendar has no 2001") }
    return day
  }()
}

extension Chains {
  // How long a template's next entry waits in one of the ways it can come.
  func wait(of arrival: Arrival) -> Wait? {
    guard let source = held(arrival.source), let template = templates[arrival.template] else {
      return nil
    }
    return arrival.pick.wait(after: source.record.string(.title), for: template)
  }
}

extension Household {
  // What each entry and template has to do with the others.
  func relations(
    in chains: Chains,
    _ arrivals: [Chains.Arrival]
  ) -> [UUID: TaskItem.Relations] {
    // Until someone picks another task, nothing has to do with anything.
    guard !chains.templates.isEmpty else { return [:] }
    var relations: [UUID: TaskItem.Relations] = [:]
    let coming = Dictionary(grouping: arrivals, by: \.template)
    for held in Array(chains.entries.values) + Array(chains.templates.values) {
      relations[held.id, default: .init()].pick = chains.scheduled(by: held.record)?.pick
    }
    for (template, arrivals) in coming {
      relations[template, default: .init()].schedulers = arrivals.compactMap { arrival in
        guard let wait = chains.wait(of: arrival) else { return nil }
        let id = arrival.source
        return TaskItem.Scheduler(id: id, wait: wait, isTemplate: chains.templates[id] != nil)
      }
    }
    let held = chains.entries.values.filter { !$0.record.isDeleted }
    for (template, entries) in Dictionary(grouping: held, by: \.record.templateID)
    where entries.count > 1 || chains.templates[template] != nil {
      let comesAgain = coming[template]?.first.flatMap(chains.wait)
        .map { TaskItem.ComesAgain(template: template, wait: $0) }
      let last = entries.compactMap { entry in entry.lastTime.map { (entry.id, $0) } }
        .max { ($0.1, $0.0.uuidString) < ($1.1, $1.0.uuidString) }
      let history = history(of: entries)
      for entry in entries {
        relations[entry.id, default: .init()].comesAgain = comesAgain
        relations[entry.id, default: .init()].isSuperseded =
          entry.lastTime != nil && entry.id != last?.0
      }
      for id in entries.map(\.id) + [template] {
        relations[id, default: .init()].history = history
        relations[id, default: .init()].doneEntries = entries.count(where: \.isCompleted)
      }
    }
    return relations
  }

  // When the entries of one task were done, the latest last, and what was checked off of each. One that
  // repeated by itself before has the times of that too.
  private func history(of entries: [HeldTask]) -> (times: [Int], items: ItemHistory) {
    var (times, items) = ([Int](), ItemHistory())
    for entry in entries {
      times += entry.record.history.done
      for turn in entry.itemHistory(at: now)?.turns ?? [] { items.add(turn.key, turn.items) }
      guard let time = entry.record.integer(.completedAt) else { continue }
      times.append(time)
      let found = entry.items(at: now)
      if !found.isEmpty { items.add(.done(time), found) }
    }
    return (times.sorted(), items)
  }

  // The deleted tasks with only the last one done of the completed entries that were deleted together.
  static func together(_ deleted: [DeletedTask], in chains: Chains) -> [DeletedTask] {
    struct Group: Hashable {
      let template: UUID?
      let deletion: SyncClock
    }
    var last: [Group: DeletedTask] = [:]
    var times: [Group: Int] = [:]
    var rest: [DeletedTask] = []
    for task in deleted {
      guard let time = task.task.completedAt, task.task.project == nil,
        let entry = chains.entries[task.id]
      else {
        rest.append(task)
        continue
      }
      let group = Group(template: entry.record.templateID, deletion: task.deletion)
      times[group, default: 0] += 1
      let other = last[group].map { ($0.task.completedAt ?? 0, $0.id.uuidString) }
      if other.map({ $0 < (time, task.id.uuidString) }) ?? true { last[group] = task }
    }
    return rest
      + last.map { group, task in
        var task = task
        task.timesAlong = times[group, default: 1] - 1
        return task
      }
  }
}

extension HeldTask {
  // Whether it is an entry that is completed, and not deleted.
  var isCompleted: Bool { !record.isDeleted && record.integer(.completedAt) != nil }

  // When it was last done, which one that repeats by itself was before it was put on its next turn.
  fileprivate var lastTime: Int? {
    record.integer(.completedAt) ?? (record.repeats == nil ? nil : record.history.done.last)
  }
}
