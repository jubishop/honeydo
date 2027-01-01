import AppSync
import Foundation
import HoneydoSync
import Observation

// The form for a new task, or for one on either list.
@MainActor
@Observable
public final class TaskFormModel: Identifiable {
  // Where a task goes: onto a list, or into a project.
  public enum Place: Hashable, Sendable {
    case list(Person)
    case project(UUID)
  }

  // A list, with the projects on it that the task can go into.
  public struct ListChoice: Identifiable, Equatable, Sendable {
    public let id: Person
    public let label: String
    public let projects: [TaskItem.Project]
  }

  // Where a new photo comes from.
  public enum PhotoSource: Sendable {
    case camera
    case library
  }

  public var draft: TaskDraft
  public var failure: String?
  // The camera or library, while its screen is open.
  public var photoSource: PhotoSource?
  // Whether a picture from the camera or library is still being read.
  public private(set) var isOpeningPhoto = false
  // The task's photo on this phone, which shows until the person changes it.
  private var savedPhoto: TaskPhoto?
  // The projects that are still to do, on both lists, and those of templates.
  private var projects: [TaskItem]
  // Which tasks schedule which others, as this phone has them now.
  private(set) var chains: Chains
  // The task as this phone has it now, or as it last had it.
  private var current: TaskItem?
  // What the person asked to open in place of the form, while it asks whether to lose their changes.
  public var leaving: Leaving?
  // Whether each of the task's saved items is checked off on this phone.
  var checks: [UUID: Bool] = [:]
  // The task being edited as the form opened, or nil for a new one.
  public let task: TaskItem?
  let original: TaskDraft
  // The ID of the task, or for a new one, what stands for it among the chains.
  let ownID: UUID
  private let viewer: Viewer
  let household: Household
  // The day that the person chose for a repeating task, from which its schedule picks the first, or nil
  // for the one the draft has.
  @ObservationIgnored var chosenDay: Day?
  // The last rule of each way to repeat that the person left, for coming back to it.
  @ObservationIgnored var leftRules: [Repeats: RepeatRule] = [:]
  // The turn as it was on the schedule among those.
  @ObservationIgnored var leftTurn = Turn()
  // What it scheduled after it's done.
  @ObservationIgnored var leftPick: UUID?
  // The due date that turning on Repeat gave the task, which picking another task takes away again.
  @ObservationIgnored var dueForRepeat: Due?
  // Opens another task or template in place of the form.
  @ObservationIgnored private let onOpen: @MainActor (UUID) -> Void
  // Closes the form, or nil once it has closed. A second tap can come before the form leaves the
  // screen, and changes nothing.
  @ObservationIgnored private var onClose: (@MainActor () -> Void)?

  init(
    household: Household,
    viewer: Viewer,
    task: TaskItem?,
    list: Person,
    project: UUID? = nil,
    projects: [TaskItem] = [],
    chains: Chains = Chains(),
    onOpen: @escaping @MainActor (UUID) -> Void = { _ in },
    onClose: @escaping @MainActor () -> Void
  ) {
    self.household = household
    self.viewer = viewer
    self.task = task
    ownID = task?.id ?? UUID()
    self.projects = projects
    self.chains = chains
    current = task
    var draft = task.map { TaskDraft($0, for: viewer.person) } ?? TaskDraft(list: list)
    if task == nil { draft.project = project }
    original = draft
    self.draft = draft
    self.onOpen = onOpen
    self.onClose = onClose
    if let task { follow(task) }
  }

  public var isNew: Bool { task == nil }

  // Whether the form can still make a project of it, which one in a project can't become.
  public var canChooseKind: Bool { isNew && !isInProject }

  // Whether it goes into a project, where it has no dates and is private when the project is.
  public var isInProject: Bool { draft.project != nil && !draft.isProject }

  // Whether it goes into Someday.
  public var isSomeday: Bool { draft.isSomeday && !isInProject && !isTemplate }

  // Whether it goes where a task has no dates, which the form keeps in case the person picks another place.
  public var isUndated: Bool { isInProject || isSomeday }

  // Whether it is a template, whose dates count from the day that its wait ends.
  public var isTemplate: Bool { draft.isTemplate }

  // Whether it goes into a template's project, and so is on no list.
  var isInTemplate: Bool {
    guard let task else { return projects.contains { $0.id == draft.project && $0.isTemplate } }
    return task.isTemplate && task.project != nil
  }

  public var title: String {
    if isTemplate { return "Edit Template" }
    return (isNew ? "New " : "Edit ") + (draft.isProject ? "Project" : "Task")
  }

  // Whether saving assigns the task, or what a template makes, to the other person.
  public var assigns: Bool {
    draft.list != viewer.person && (isNew || draft.list != original.list)
  }

  // Whether that can notify them at once, which nothing about a template does.
  public var canNotifyNow: Bool { assigns && !isTemplate && !isInTemplate }

  // Whether the task may go on either list, which one that is done has to be put back for.
  public var canChooseList: Bool { task?.isCompleted != true && !isInTemplate }

  // Both lists, each with the projects on it that the task can go into, which a project itself can't, and
  // neither can a template, since a task in one has no dates.
  public var lists: [ListChoice] {
    viewer.lists.map { choice in
      let projects = draft.isProject || isTemplate ? [] : projects(on: choice.person)
      return ListChoice(id: choice.person, label: choice.label, projects: projects)
    }
  }

  private func projects(on list: Person) -> [TaskItem.Project] {
    var projects =
      projects.filter {
        $0.list == list && $0.isTemplate == isInTemplate && canTake($0)
      }
      .map { TaskItem.Project(id: $0.id, title: $0.title) }
    // Its own is there even when that is done.
    if let own = task?.project, list == original.list,
      !projects.contains(where: { $0.id == own.id })
    {
      projects.append(own)
    }
    return projects
  }

  // Whether the task fits in a project, and isn't one that the other person assigned, which nothing hides
  // from them, when that is private.
  private func canTake(_ project: TaskItem) -> Bool {
    if project.id == original.project { return true }
    return project.tasks.count < SyncLimits.projectTasks
      && (!project.isPrivate || original.list != viewer.person || task?.assignedBy == nil)
  }

  public var place: Place {
    get { isInProject ? draft.project.map(Place.project) ?? .list(draft.list) : .list(draft.list) }
    set {
      switch newValue {
      case .list(let list): (draft.project, draft.list) = (nil, list)
      case .project(let id):
        guard let list = lists.first(where: { $0.projects.contains { $0.id == id } }) else {
          return
        }
        (draft.project, draft.list) = (id, list.id)
      }
    }
  }

  // Where the task goes, as the form names that: whose list, or its project.
  public var placeLabel: String {
    let projects = lists.flatMap(\.projects)
    return projects.first { isInProject && $0.id == draft.project }?.title
      ?? viewer.label(of: draft.list)
  }

  // Whether a private task goes into a project that the other person sees.
  public var becomesVisible: Bool {
    guard isInProject, draft.project != original.project, draft.isPrivate,
      let project = projects.first(where: { $0.id == draft.project })
    else { return false }
    return !project.isPrivate
  }

  // Who assigned the task to the person, or nil when nobody did.
  public var assigner: String? {
    guard let assigner = task?.assignedBy, assigner != viewer.person else { return nil }
    return viewer.names[assigner]
  }

  // Whether the task can be hidden from the other person: only one on the person's own list, or that
  // they are moving there, unless the other person assigned it, or a task in it, to them. One in a project
  // is private when that is.
  public var canBePrivate: Bool { isOwn && unhideable == nil }

  // The same, whatever is linked to it.
  var isOwn: Bool {
    guard !isInProject, draft.list == viewer.person else { return false }
    guard original.list == viewer.person, let task else { return true }
    return ([task] + task.tasks).allSatisfy { $0.assignedBy == nil }
  }

  // Whether saving leaves the task hidden from the other person.
  var isHidden: Bool { canBePrivate && draft.isPrivate }

  var person: Person { viewer.person }

  // When another entry of the same task comes, or nil when none does.
  public var comesAgain: TaskItem.ComesAgain? { current?.comesAgain }

  // For a template, all that schedules it, the soonest first.
  public var schedulers: [TaskItem.Scheduler] { current?.schedulers ?? [] }

  // A task or template that the person asked to open, though the form has changes.
  public struct Leaving: Equatable, Sendable {
    let id: UUID
    public let title = "Close Without Saving?"
    public let message = "Your changes will be lost."
  }

  // Opens what schedules a template, or the template that an entry comes from, in place of the form.
  public func open(_ id: UUID) {
    if hasChanges { leaving = Leaving(id: id) } else { leave(for: id) }
  }

  public func leave(_ leaving: Leaving) { leave(for: leaving.id) }

  private func leave(for id: UUID) {
    guard onClose != nil else { return }
    onClose = nil
    onOpen(id)
  }

  // What became of the task's past turns, the latest first.
  public var history: [HistoryEntry] { task?.history(in: household.calendar) ?? [] }

  public var otherName: String { viewer.names[viewer.person.other] }

  // When a task starts, as its form offers that. A template's has only a switch.
  public enum Starts: Hashable, Sendable, CaseIterable {
    case now
    case onDate
    case someday

    public var label: String {
      switch self {
      case .now: "Now"
      case .onDate: "On a Date"
      case .someday: "Someday"
      }
    }
  }

  // Someday leaves the dates as they are, so picking another brings them back.
  public var starts: Starts {
    get { isSomeday ? .someday : hasStartDate ? .onDate : .now }
    set {
      draft.isSomeday = newValue == .someday
      if newValue != .someday { hasStartDate = newValue == .onDate }
    }
  }

  // The start date begins at tomorrow, since a task that starts today waits for nothing.
  public var hasStartDate: Bool {
    get { draft.start != nil }
    set {
      guard newValue != hasStartDate else { return }
      guard !isTemplate else {
        draft.start = newValue ? .day(.that) : nil
        if !newValue, draft.due == nil { draft.due = .day(.that) }
        countDates()
        return
      }
      guard newValue else {
        draft.start = nil
        dateRemoved()
        return
      }
      let now = household.now
      startDate = household.calendar.date(byAdding: .day, value: 1, to: now) ?? now
    }
  }

  public var hasStartTime: Bool {
    get { draft.hasStartTime }
    set {
      guard newValue != hasStartTime else { return }
      setStart(to: newValue ? suggestedTime(on: startDate) : startDate, isTime: newValue)
    }
  }

  // The start date and any time, as the pickers show and set them.
  public var startDate: Date {
    get { draft.start?.date(in: household.calendar) ?? household.now }
    set { setStart(to: newValue, isTime: hasStartTime) }
  }

  // What the start's pickers offer: nothing after the task is due. Edits on two phones can merge into
  // a start that is, which they still show.
  public var startDates: ClosedRange<Date> { .distantPast...max(latestStart, startDate) }

  public var hasDueDate: Bool {
    get { draft.due != nil }
    set {
      guard newValue != hasDueDate else { return }
      guard !isTemplate else {
        draft.due = newValue ? .day(.that) : nil
        if !newValue, draft.start == nil { draft.start = .day(.that) }
        countDates()
        return
      }
      guard newValue else {
        draft.due = nil
        dateRemoved()
        return
      }
      dueDate = household.now
    }
  }

  public var hasDueTime: Bool {
    get { draft.hasDueTime }
    set {
      guard newValue != hasDueTime else { return }
      setDue(to: newValue ? suggestedTime(on: dueDate) : dueDate, isTime: newValue)
    }
  }

  // The due date and any time, as the pickers show and set them.
  public var dueDate: Date {
    get { draft.due?.date(in: household.calendar) ?? household.now }
    set { setDue(to: newValue, isTime: hasDueTime) }
  }

  // What the due date's pickers offer: nothing before the task starts, but what it already has.
  public var dueDates: ClosedRange<Date> { min(earliestDue, dueDate)...Date.distantFuture }

  // A start after the due date becomes the latest one that isn't, and a due date before the start the
  // earliest.
  private func setStart(to date: Date, isTime: Bool) {
    draft.start = due(at: min(date, latestStart), isTime: isTime)
    chosenDay = nil
  }

  private func setDue(to date: Date, isTime: Bool) {
    draft.due = due(at: max(date, earliestDue), isTime: isTime)
    chosenDay = nil
  }

  private func due(at date: Date, isTime: Bool) -> Due {
    isTime ? Due(at: date) : .day(Day(date, in: household.calendar))
  }

  // The due time, or the last minute of the due date.
  private var latestStart: Date {
    guard let due = draft.due else { return .distantFuture }
    let date = due.date(in: household.calendar)
    guard !due.isTime, let day = household.calendar.dateInterval(of: .day, for: date) else {
      return date
    }
    return day.end - 60
  }

  private var earliestDue: Date { draft.start?.date(in: household.calendar) ?? .distantPast }

  // The time a date gets at first: the next hour of today, or 9:00 AM of another day.
  private func suggestedTime(on date: Date) -> Date {
    let (now, calendar) = (household.now, household.calendar)
    let today = calendar.isDate(date, inSameDayAs: now)
    let hour = today ? calendar.component(.hour, from: now) + 1 : 9
    // The last hour of the day has no next one.
    let time = hour < 24 ? (hour: hour, minute: 0) : (hour: 23, minute: 59)
    return calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: date) ?? date
  }

  // Whom the task's reminders notify, as the form heads them.
  public var notifyLabel: String {
    draft.list == viewer.person ? "Notify" : "Notify \(viewer.names[draft.list])"
  }

  // Whether to notify them at another time than when it is due, which starts at the next hour.
  public var hasNotifyTime: Bool {
    get { draft.notifyAt != nil }
    set {
      guard newValue != hasNotifyTime else { return }
      guard newValue else {
        draft.notifyAt = nil
        return
      }
      guard !isTemplate else {
        notifyTime = suggestedTime(on: Day.that.start(in: household.calendar))
        return
      }
      let now = household.now
      notifyTime = household.calendar.dateInterval(of: .hour, for: now)?.end ?? now
    }
  }

  // That other time, as its picker shows and sets it.
  public var notifyTime: Date {
    get {
      draft.notifyAt.map(Date.init(milliseconds:)) ?? household.now
    }
    set { draft.notifyAt = newValue.milliseconds }
  }

  // The first time the picker offers. One that has passed would notify nobody, so only the task's
  // own can be earlier than now. A template's is at a time of a day to come.
  public var earliestNotifyTime: Date {
    isTemplate ? .distantPast : min(household.now, notifyTime)
  }

  // The photo the task has once it is saved.
  public var photo: TaskPhoto? {
    switch draft.photo {
    case .set(let photo): .new(photo)
    case .remove: nil
    case nil: savedPhoto
    }
  }

  // Makes a picture from the camera or library the photo, once `load` reads it, which can take a
  // moment for one kept in iCloud.
  public func openPhoto(_ load: @Sendable () async throws -> Data?) async {
    guard !isOpeningPhoto else { return }
    isOpeningPhoto = true
    defer { isOpeningPhoto = false }
    do {
      guard let picture = try await load() else { throw PhotoPreparation.Failure.unreadable }
      draft.photo = .set(try await PhotoPreparation.photo(from: picture))
    } catch {
      failure = "That photo couldn't be opened. Try another."
    }
  }

  public func removePhoto() {
    draft.photo = savedPhoto == nil ? nil : .remove
  }

  // Follows the photo and the checks of the task being edited as `find` has them now, since a photo can
  // arrive from the server, or either change on another phone, while the form is open. So can the projects
  // that it can go into, and one that is gone leaves the task on its list, hidden if the project was, and so
  // can what schedules what.
  func follow(_ find: (UUID) -> TaskItem?, projects: [TaskItem], chains: Chains) {
    let last = self.projects.first { $0.id == draft.project }
    self.projects = projects
    self.chains = chains
    if case .project(let id) = place,
      !lists.contains(where: { $0.projects.contains { $0.id == id } })
    {
      draft.project = nil
      if last?.isPrivate == true { draft.isPrivate = true }
    }
    guard let task, let now = find(task.id) else { return }
    follow(now)
  }

  private func follow(_ now: TaskItem) {
    current = now
    savedPhoto = now.photo
    for item in now.checklist { checks[item.id] = item.isChecked }
  }

  // Says that nothing on the phone could open a link in the note.
  public func failed(toOpen link: NoteLink) {
    failure = "\(link.text) couldn't be opened."
  }

  // Whether closing the form would lose something, as a picture that is still being read.
  public var hasChanges: Bool { draft.settled(over: original) != original || isOpeningPhoto }

  public var canSave: Bool {
    draft.hasValidTitle && draft.hasValidNote && draft.hasValidItems && !isOpeningPhoto
      && !needsPick && !hidesOneOfTwo
  }

  public func save() {
    guard canSave else { return }
    finish {
      if let task {
        try household.save(draft, over: original, to: task.id)
      } else {
        try household.add(draft)
      }
    }
  }

  // Whether the task being edited has a next turn to go on to.
  public var canSkip: Bool { task?.hasNext == true }

  // Goes on to that without doing the one that was asked about.
  public func skip(_ question: SkipQuestion) {
    finish { try household.skip(question) }
  }

  // What to ask before skipping the task, or nil for one that can't be. Skipping saves nothing else.
  public var skipQuestion: SkipQuestion? {
    var question = task.flatMap { household.skipQuestion(for: $0, in: chains) }
    if hasChanges { question?.message += " Your unsaved changes will be lost." }
    return question
  }

  // Whether the form offers to delete what it edits. What schedules a template would go on making entries of
  // it.
  public var canDelete: Bool { !isNew && !isTemplate }

  // Deletes the task being edited. A repeating one goes with every turn.
  public func delete() {
    guard let task else { return }
    finish { try household.delete(task.id) }
  }

  // What to ask before deleting the task, or nil for a new one.
  public var deletion: DeletionQuestion? { task.map { household.deletion(of: $0, in: chains) } }

  // Closes the form once a change to the lists goes through.
  private func finish(_ change: () throws -> Void) {
    guard let onClose else { return }
    do {
      try change()
      self.onClose = nil
      onClose()
    } catch {
      failure = error.localizedDescription
    }
  }
}
