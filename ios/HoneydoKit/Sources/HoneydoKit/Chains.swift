import AppSync
import Foundation
import GRDB
import HoneydoSync

// Which tasks schedule which others when they are checked off: the entries, each a task on a list by itself,
// deleted and completed ones included, the templates that new ones are made from, and what each of both picks.
struct Chains: Hashable, Sendable {
  // By their IDs.
  private(set) var entries: [UUID: HeldTask]
  // Those that have ended too.
  private(set) var templates: [UUID: HeldTask]

  // What is in a project is none of either.
  init(entries: [HeldTask] = [], templates: [HeldTask] = []) {
    func byID(_ held: [HeldTask]) -> [UUID: HeldTask] {
      Dictionary(uniqueKeysWithValues: held.filter { $0.project == nil }.map { ($0.id, $0) })
    }
    (self.entries, self.templates) = (byID(entries), byID(templates))
  }

  // One way in which a template's next entry can come.
  struct Arrival: Hashable, Sendable {
    let template: UUID
    // The entry or template that schedules it.
    let source: UUID
    let pick: Pick
    // The soonest that it could come.
    let day: Day
    // How many check-offs away that is.
    let steps: Int
    // The place of the entry that leads to it, among those that lead to any.
    fileprivate let rank: Int

    // Whether it comes sooner than another, or as soon and first.
    fileprivate func isBefore(_ other: Arrival) -> Bool {
      (day, steps, rank) < (other.day, other.steps, other.rank)
    }
  }

  // The pick of an entry or template that counts, with the template that it names. One that this phone lacks,
  // or that is hidden while this one isn't or the other way around, schedules nothing.
  func scheduled(by record: SyncRecord) -> (pick: Pick, template: HeldTask)? {
    guard let pick = record.pick, let template = templates[pick.template],
      template.record.isPrivate == record.isPrivate
    else { return nil }
    return (pick, template)
  }

  // Each way in which each template that lasts can have its next entry, the soonest first: as if every entry
  // that is still to do were checked off today, or on the day it starts if that is still ahead, and each one
  // after it on the day it comes. A template that isn't here has ended.
  func arrivals(at now: Date, in calendar: Calendar) -> [Arrival] {
    let today = Day(now, in: calendar)
    var waiting = toDo(at: now, in: calendar).enumerated()
      .compactMap { rank, entry in
        let start = Due(entry.record.value(.start)).map { $0.day(in: calendar) }
        let day = start.map { max(today, $0) } ?? today
        return arrival(from: entry, checkedOffOn: day, steps: 1, rank: rank)
      }
    var arrivals: [Arrival] = []
    var reached: Set<UUID> = []
    while let index = waiting.indices.min(by: { waiting[$0].isBefore(waiting[$1]) }) {
      let next = waiting.remove(at: index)
      arrivals.append(next)
      guard reached.insert(next.template).inserted, let template = templates[next.template],
        let further = arrival(
          from: template,
          checkedOffOn: next.day,
          steps: next.steps + 1,
          rank: next.rank
        )
      else { continue }
      waiting.append(further)
    }
    return arrivals
  }

  private func arrival(
    from held: HeldTask,
    checkedOffOn day: Day,
    steps: Int,
    rank: Int
  ) -> Arrival? {
    guard let (pick, template) = scheduled(by: held.record) else { return nil }
    // One with only a due date is on the list from the check-off on.
    let comes = template.record.templateDates.start == nil ? day : pick.day(after: day)
    return Arrival(
      template: template.id,
      source: held.id,
      pick: pick,
      day: comes,
      steps: steps,
      rank: rank
    )
  }

  // The entries to do, in the order of their list, those that are still to start last.
  private func toDo(at now: Date, in calendar: Calendar) -> [HeldTask] {
    entries.values.filter { $0.isToDo }
      .map { entry in
        let start = Due(entry.record.value(.start)).map { $0.date(in: calendar) }
        return (entry: entry, start: start.flatMap { $0 > now ? $0 : nil } ?? .distantPast)
      }
      .sorted { one, other in
        guard one.start == other.start else { return one.start < other.start }
        let (position, others) = (
          one.entry.record.string(.position), other.entry.record.string(.position)
        )
        return (position, one.entry.id.uuidString) > (others, other.entry.id.uuidString)
      }
      .map(\.entry)
  }

  // The templates that last, by their IDs.
  func lasting(at now: Date, in calendar: Calendar) -> Set<UUID> {
    Set(arrivals(at: now, in: calendar).map(\.template))
  }

  // Those that last now but not once these are the chains, that of the entry that changes first.
  func ending(
    by later: Chains,
    changing entry: UUID?,
    at now: Date,
    in calendar: Calendar
  ) -> [HeldTask] {
    let left = later.lasting(at: now, in: calendar)
    var ids: [UUID] = []
    for arrival in arrivals(at: now, in: calendar)
    where !left.contains(arrival.template) && !ids.contains(arrival.template) {
      ids.append(arrival.template)
    }
    if let own = entry.flatMap({ entries[$0]?.record.templateID }),
      let index = ids.firstIndex(of: own)
    {
      ids.insert(ids.remove(at: index), at: 0)
    }
    return ids.compactMap { templates[$0] }
  }

  // Where a chain leads.
  enum End: Hashable, Sendable {
    // It comes back to where it was.
    case goesAround
    // This is the last to come.
    case after(HeldTask)
  }

  // Where the chain that begins with a template's entry leads, or nil for one that isn't here.
  func end(from template: UUID) -> End? {
    guard var last = templates[template] else { return nil }
    var passed: Set<UUID> = [template]
    while let next = scheduled(by: last.record)?.template {
      guard passed.insert(next.id).inserted else { return .goesAround }
      last = next
    }
    return .after(last)
  }

  // The entries of a task that aren't deleted, by its template's ID, the one made last at the end. The task
  // that the template was made from comes first.
  func entries(of template: UUID) -> [HeldTask] {
    entries.values.filter { $0.record.templateID == template && !$0.record.isDeleted }
      .sorted(by: Self.isMadeBefore)
  }

  private static func isMadeBefore(_ one: HeldTask, _ other: HeldTask) -> Bool {
    let (made, others) = (
      one.record.fields[.template]?.clock, other.record.fields[.template]?.clock
    )
    guard let made, let others else {
      return made == nil && others == nil
        ? one.id.uuidString < other.id.uuidString : made == nil
    }
    return made < others
  }

  // The entry that a template is made from: one that is still to do if there is any, and the last one made.
  func original(of template: UUID) -> HeldTask? { Self.original(entries(of: template)) }

  // The same for every template, or one that could be made, by its ID.
  var originals: [UUID: HeldTask] {
    let made = entries.values.filter { !$0.record.isDeleted }.sorted(by: Self.isMadeBefore)
    return Dictionary(grouping: made, by: \.record.templateID).compactMapValues(Self.original)
  }

  private static func original(_ entries: [HeldTask]) -> HeldTask? {
    entries.last(where: \.isToDo) ?? entries.last
  }

  // These without an entry.
  func without(_ entry: UUID) -> Chains {
    var chains = self
    chains.entries[entry] = nil
    return chains
  }

  // These with another entry or template, or with this one in place of theirs.
  func adding(_ held: HeldTask) -> Chains {
    var chains = self
    if held.record.isTemplate {
      chains.templates[held.id] = held
    } else {
      chains.entries[held.id] = held
    }
    return chains
  }

  // These with another pick for an entry or template.
  func setting(_ pick: Pick?, of id: UUID) -> Chains {
    writing([.repeats: pick?.value ?? .null], to: id)
  }

  // These with some of them hidden or shown.
  func hiding(_ ids: [UUID], _ isPrivate: Bool) -> Chains {
    ids.reduce(self) { chains, id in
      guard let held = chains.held(id), let list = held.list else { return chains }
      return chains.writing(list.marking(isPrivate), to: id)
    }
  }

  private func writing(_ values: [FieldName: FieldValue], to id: UUID) -> Chains {
    guard var held = held(id) else { return self }
    // Later than all that it holds.
    let time = held.record.fields.values.map(\.clock.time).max() ?? 0
    let clock = SyncClock(time: time + 1, counter: 0, phone: id)
    for (field, value) in values { held.record.fields[field] = SyncField(value, clock: clock) }
    return adding(held)
  }
}

extension SyncRecord {
  // Whether it is an entry that is neither completed nor deleted.
  var isToDo: Bool { !isDeleted && integer(.completedAt) == nil }
}

extension HeldTask {
  var isToDo: Bool { record.isToDo }
}

extension Pick {
  // Such as "3 days".
  var interval: String { unit.count(every) }

  // How long a template's next entry waits for one with this title.
  func wait(after title: String, for template: HeldTask) -> Wait {
    Wait(
      time: "\(interval) after \(title)",
      isDue: template.record.templateDates.start == nil
    )
  }
}

extension Household {
  // The chains as this phone holds them.
  func chains(in db: Database) throws -> Chains {
    Chains(entries: try heldTasks(in: db), templates: try heldTemplates(in: db))
  }
}
