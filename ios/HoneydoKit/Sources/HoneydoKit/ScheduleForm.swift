import AppSync
import Foundation
import HoneydoSync

// Which other task the form's task schedules, and what comes of that.
extension TaskFormModel {
  // A task that this one can schedule, once, however many entries it has.
  public struct PickChoice: Identifiable, Hashable, Sendable {
    // Its template's, whether or not there is one yet.
    public let id: UUID
    public let title: String
    // What tells it from another with the same title: that it is a project, when it starts, is due, or comes, or
    // that it is completed or in Someday, and how its note begins.
    public let detail: String
  }

  // Those on one person's list.
  public struct PickSection: Identifiable, Hashable, Sendable {
    public let id: Person
    public let label: String
    public let choices: [PickChoice]
  }

  // The tasks to pick from that a search finds, by whose list they are on. A private task schedules only
  // private ones, and any other only those that both people see.
  public func pickSections(matching search: String) -> [PickSection] {
    let choices = choices()
    return lists.compactMap { list in
      let found = choices.filter { $0.list == list.id && $0.matches(search) }.map(\.choice)
      return found.isEmpty ? nil : PickSection(id: list.id, label: list.label, choices: found)
    }
  }

  private struct Candidate {
    let choice: PickChoice
    let list: Person
    let note: String
    let group: Group
    // When it starts or comes, or how long before now it was done, or 0 for one that is on its list.
    let time: Int
    let position: String

    // The groups of a list, in their order.
    enum Group: Int { case open, upcoming, someday, completed }

    func matches(_ search: String) -> Bool {
      let search = SyncText.trimmed(search)
      return search.isEmpty
        || [choice.title, note].contains { $0.localizedStandardContains(search) }
    }

    func isBefore(_ other: Candidate) -> Bool {
      guard (group, time) == (other.group, other.time) else {
        return (group.rawValue, time) < (other.group.rawValue, other.time)
      }
      return (position, choice.id.uuidString) > (other.position, other.choice.id.uuidString)
    }
  }

  private func choices() -> [Candidate] {
    let arrivals = chains.arrivals(at: household.now, in: household.calendar)
    let coming = Dictionary(arrivals.map { ($0.template, $0) }) { first, _ in first }
    let own = chains.held(ownID)?.record
    let ownTemplate = own.map { $0.isTemplate ? $0.id : $0.templateID }
    let originals = chains.originals
    let (now, calendar) = (household.now, household.calendar)
    return Set(originals.keys).union(coming.keys).subtracting([ownTemplate].compactMap(\.self))
      .compactMap { id -> Candidate? in
        let (original, arrival) = (originals[id], coming[id])
        guard let held = arrival == nil ? original : chains.templates[id], let list = held.list,
          held.record.fields[.title] != nil, held.record.isPrivate == isHidden
        else { return nil }
        let isToDo = original?.isToDo == true
        let time =
          isToDo || arrival == nil
          ? original.flatMap { when($0) } : arrival.flatMap(chains.wait)?.fullLabel
        let place: (group: Candidate.Group, time: Int)
        if let original, isToDo {
          let start = original.record.turn(at: now).start
            .flatMap { $0.isAhead(of: now, in: calendar) ? $0.date(in: calendar) : nil }
          place =
            start.map { (.upcoming, $0.milliseconds) }
            ?? (original.record.isSomeday ? .someday : .open, 0)
        } else if let arrival {
          place = (.upcoming, arrival.day.start(in: calendar).milliseconds)
        } else {
          place = (.completed, now.milliseconds - (original?.record.integer(.completedAt) ?? 0))
        }
        let note = held.record.string(.note)
        let line = note.split(whereSeparator: \.isNewline).first.map(String.init)
        let detail = [held.record.isProject ? "Project" : nil, time, line].compactMap(\.self)
        return Candidate(
          choice: PickChoice(
            id: id,
            title: held.record.string(.title),
            detail: detail.joined(separator: " \u{00B7} ")
          ),
          list: list,
          note: note,
          group: place.group,
          time: place.time,
          position: (original ?? held).record.string(.position)
        )
      }
      .sorted { $0.isBefore($1) }
  }

  // When a task starts or is due, or that it is completed or in Someday, or nil for another without dates.
  private func when(_ held: HeldTask) -> String? {
    guard held.isToDo else { return "Completed" }
    guard !held.record.isSomeday else { return "Someday" }
    let turn = held.record.turn(at: household.now)
    let (now, calendar) = (household.now, household.calendar)
    if let start = turn.start, start.isAhead(of: now, in: calendar) {
      return "Starts \(start.text(at: now, in: calendar))"
    }
    return turn.due.map { "Due \($0.text(at: now, in: calendar))" }
  }

  // The template of the task that this one schedules, or nil for this one itself.
  public var picked: UUID? { draft.picked }

  // What the Schedule row says that checking this off schedules.
  public var pickLabel: String {
    guard draft.picked != nil else { return isTemplate ? "Choose" : "This task" }
    return pickedTemplate?.record.string(.title) ?? "A task that is gone"
  }

  // Whether a template is to schedule something after it's done, and nothing is picked yet.
  var needsPick: Bool { isTemplate && draft.repeats != nil && draft.picked == nil }

  // Whether the template was picked, or is as the form opened with it.
  private var isNewlyPicked: Bool { draft.picked != nil && draft.picked != original.picked }

  // The template of the picked task as saving leaves it: the one that lasts, or one made anew.
  private var pickedTemplate: HeldTask? {
    guard let pick = draft.pick else { return nil }
    let held = chains.templates[pick.template]
    guard isNewlyPicked, !lasts(pick.template),
      let original = chains.original(of: pick.template)
    else { return held }
    let values = original.record.content.merging(original.record.belonging) { $1 }
      .merging(chains.templateValues(for: original, at: household.now, in: pick.calendar)) { $1 }
    let clock = SyncClock(time: household.now.milliseconds, counter: 0, phone: pick.template)
    return HeldTask(
      SyncRecord(
        type: .template,
        id: pick.template,
        fields: values.mapValues { SyncField($0, clock: clock) }
      )
    )
  }

  // Whether the picked task is private and this one isn't, or the other way around.
  var hidesOneOfTwo: Bool {
    guard isNewlyPicked, !isUndated, let template = pickedTemplate else { return false }
    return template.record.isPrivate != isHidden
  }

  // The chains with what the draft picks, and nothing hidden or shown yet.
  private var pickedChains: Chains {
    guard !isInProject else { return chains.without(ownID) }
    var picked = chains
    if chains.held(ownID) == nil {
      let clock = SyncClock.zero(phone: ownID)
      let values: [FieldName: FieldValue] = [
        .title: .string(draft.title), .list: .id(draft.list.id),
      ]
      let fields = values.merging(draft.list.marking(isHidden)) { $1 }
        .mapValues { SyncField($0, clock: clock) }
      picked = picked.adding(HeldTask(SyncRecord(type: .task, id: ownID, fields: fields)))
    }
    guard !isUndated else { return picked.setting(nil, of: ownID) }
    if let template = pickedTemplate { picked = picked.adding(template) }
    return picked.setting(draft.pick, of: ownID)
  }

  // The entries and templates that hiding or showing this one takes along.
  private var linked: [HeldTask] {
    chains.held(ownID) == nil ? [] : pickedChains.linked(to: ownID)
  }

  // The one of them that can't be hidden, if any. One that was deleted keeps nothing from it.
  var unhideable: HeldTask? {
    linked.first { !$0.record.isDeleted && !chains.canHide($0, person) }
  }

  // Whether that alone keeps the task from being private.
  public var isKeptVisible: Bool { isOwn && unhideable != nil }

  // The chains as saving leaves them.
  private var savedChains: Chains {
    guard !isInProject else { return pickedChains }
    return pickedChains.hiding(linked.map(\.id) + [ownID], isHidden)
  }

  // What the picked task does once this one is checked off, and where the chain ends.
  var scheduleSummary: String? {
    guard draft.repeats != nil else { return nil }
    guard let pick = draft.pick, let template = pickedTemplate else {
      return "Pick a task to schedule when this is checked off."
    }
    let wait = pick.wait(after: "this is checked off", for: template)
    let title = template.record.string(.title)
    var parts = ["\(title) \(wait.isDue ? "is due" : "starts") \(wait.time)."]
    switch savedChains.end(from: pick.template) {
    case .goesAround: parts.append("They go around.")
    case .after(let last): parts.append("Nothing comes after \(last.record.string(.title)).")
    case nil: break
    }
    if isNewlyPicked, !lasts(pick.template),
      chains.original(of: pick.template)?.record.repeats != nil
    {
      parts.append("What this schedules won't repeat by itself.")
    }
    return parts.joined(separator: " ")
  }

  private func lasts(_ template: UUID) -> Bool {
    chains.lasting(at: household.now, in: household.calendar).contains(template)
  }

  // Which templates end once the form is saved, or why it can't be, or nil for neither.
  public var scheduleWarning: String? {
    if hidesOneOfTwo {
      return isHidden
        ? "\(pickLabel) isn't private, so a private task can't schedule it."
        : "\(pickLabel) is private, so only a private task can schedule it."
    }
    guard task != nil else { return nil }
    let ending = chains.ending(
      by: savedChains,
      changing: ownID,
      at: household.now,
      in: household.calendar
    )
    return household.templates(ending, go: "once you save")
  }

  // What else is hidden or shown with the task once the form is saved, or why it can't be private, or nil for
  // neither.
  public var linkedPrivacy: String? {
    if isOwn, let held = unhideable {
      let why =
        held.list == person
        ? "\(otherName) assigned \((held.assigned ?? held.record).string(.title)) to you"
        : "\(held.record.string(.title)) is on \(otherName)'s list"
      return "This can't be private, since \(why)."
    }
    guard let record = chains.held(ownID)?.record, record.isPrivate != isHidden, !isInProject,
      !hidesOneOfTwo
    else { return nil }
    var titles: [String] = []
    for held in linked where !held.record.isDeleted {
      let title = held.record.string(.title)
      if title != original.title, !titles.contains(title) { titles.append(title) }
    }
    guard !titles.isEmpty else { return nil }
    let names = titles.sorted().inWords(household.calendar)
    return isHidden
      ? "\(names) \(titles.count == 1 ? "is" : "are") hidden too."
      : "\(otherName) will see \(names) too."
  }
}

// A template's dates, which the form counts from the day that its wait ends.
extension TaskFormModel {
  // The due date goes to that day once there is no start, and a time to notify keeps its distance.
  func countDates() {
    let calendar = household.calendar
    draft.turn = TemplateDates(draft.turn, in: calendar).turn(on: .that, in: calendar)
  }

  // How many days after that day it is due.
  public var dueDays: Int {
    get { draft.due.map { days($0) } ?? 0 }
    set {
      guard let due = draft.due else { return }
      dueDate = moved(due, to: newValue)
    }
  }

  // The same of the other time to notify, which can be before it.
  public var notifyDays: Int {
    get { draft.notifyAt.map { days(.time($0)) } ?? 0 }
    set {
      guard let time = draft.notifyAt else { return }
      notifyTime = moved(.time(time), to: newValue)
    }
  }

  private func days(_ due: Due) -> Int {
    due.day(in: household.calendar).days(after: .that)
  }

  private func moved(_ due: Due, to days: Int) -> Date {
    var offset = Offset(due, from: .that, in: household.calendar)
    offset.days = days
    return offset.due(from: .that, in: household.calendar).date(in: household.calendar)
  }

  // The days that the form offers for each, with the one it has.
  public var dueDayChoices: ClosedRange<Int> { 0...max(365, dueDays) }
  public var notifyDayChoices: ClosedRange<Int> { min(-30, notifyDays)...max(365, notifyDays) }

  // Such as "That day", "2 days after", or "1 day before".
  public func label(ofDays days: Int) -> String {
    guard days != 0 else { return "That day" }
    return "\(RepeatRule.Unit.day.count(abs(days))) \(days > 0 ? "after" : "before")"
  }
}
