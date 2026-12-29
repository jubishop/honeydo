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
  // The projects that are still to do, on both lists.
  private var projects: [TaskItem]
  // Whether each of the task's saved items is checked off on this phone.
  var checks: [UUID: Bool] = [:]
  // The task being edited as the form opened, or nil for a new one.
  public let task: TaskItem?
  let original: TaskDraft
  private let viewer: Viewer
  let household: Household
  // The day that the person chose for a repeating task, from which its schedule picks the first, or nil
  // for the one the draft has.
  @ObservationIgnored var chosenDay: Day?
  // The last rule of each way to repeat that the person left, for coming back to it.
  @ObservationIgnored var leftRules: [Repeats: RepeatRule] = [:]
  // The turn as it was on the schedule among those.
  @ObservationIgnored var leftTurn = Turn()
  // Closes the form, or nil once a change has. A second tap can come before the form leaves the
  // screen, and changes nothing.
  @ObservationIgnored private var onClose: (@MainActor () -> Void)?

  init(
    household: Household,
    viewer: Viewer,
    task: TaskItem?,
    list: Person,
    project: UUID? = nil,
    projects: [TaskItem] = [],
    onClose: @escaping @MainActor () -> Void
  ) {
    self.household = household
    self.viewer = viewer
    self.task = task
    self.projects = projects
    var draft = task.map { TaskDraft($0, for: viewer.person) } ?? TaskDraft(list: list)
    if task == nil { draft.project = project }
    original = draft
    self.draft = draft
    self.onClose = onClose
    if let task { follow(task) }
  }

  public var isNew: Bool { task == nil }

  // Whether the form can still make a project of it, which one in a project can't become.
  public var canChooseKind: Bool { isNew && !isInProject }

  // Whether it goes into a project, where it has no dates and is private when the project is.
  public var isInProject: Bool { draft.project != nil && !draft.isProject }

  public var title: String {
    (isNew ? "New " : "Edit ") + (draft.isProject ? "Project" : "Task")
  }

  // Whether saving assigns the task to the other person.
  public var assigns: Bool {
    draft.list != viewer.person && (isNew || draft.list != original.list)
  }

  // Whether the task may go on either list, which one that is done has to be put back for.
  public var canChooseList: Bool { task?.isCompleted != true }

  // Both lists, each with the projects on it that the task can go into, which a project itself can't.
  public var lists: [ListChoice] {
    viewer.lists.map { choice in
      let projects = draft.isProject ? [] : projects(on: choice.person)
      return ListChoice(id: choice.person, label: choice.label, projects: projects)
    }
  }

  private func projects(on list: Person) -> [TaskItem.Project] {
    var projects = projects.filter { $0.list == list && canTake($0) }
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
  public var canBePrivate: Bool {
    guard !isInProject, draft.list == viewer.person else { return false }
    guard original.list == viewer.person, let task else { return true }
    return ([task] + task.tasks).allSatisfy { $0.assignedBy == nil }
  }

  // What became of the task's past turns, the latest first.
  public var history: [HistoryEntry] { task?.history(in: household.calendar) ?? [] }

  public var otherName: String { viewer.names[viewer.person.other] }

  // The start date begins at tomorrow, since a task that starts today waits for nothing.
  public var hasStartDate: Bool {
    get { draft.start != nil }
    set {
      guard newValue != hasStartDate else { return }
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
  // own can be earlier than now.
  public var earliestNotifyTime: Date { min(household.now, notifyTime) }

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
  // that it can go into, and one that is gone leaves the task on its list, hidden if the project was.
  func follow(_ find: (UUID) -> TaskItem?, projects: [TaskItem]) {
    let last = self.projects.first { $0.id == draft.project }
    self.projects = projects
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
    var question = task.flatMap(household.skipQuestion)
    if hasChanges { question?.message += " Your unsaved changes will be lost." }
    return question
  }

  // Deletes the task being edited. A repeating one goes with every turn.
  public func delete() {
    guard let task else { return }
    finish { try household.delete(task.id) }
  }

  // What to ask before deleting the task, or nil for a new one.
  public var deletion: DeletionQuestion? { task.map(household.deletion) }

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
