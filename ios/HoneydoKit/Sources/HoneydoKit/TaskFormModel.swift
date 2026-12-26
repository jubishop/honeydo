import Foundation
import HoneydoSync
import Observation

// The form for a new task, or for one the person may edit.
@MainActor
@Observable
public final class TaskFormModel: Identifiable {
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
  // The task being edited, or nil for a new one.
  private let task: TaskItem?
  private let original: TaskDraft
  private let viewer: Viewer
  private let household: Household
  // Closes the form, or nil once a change has. A second tap can come before the form leaves the
  // screen, and changes nothing.
  @ObservationIgnored private var onClose: (@MainActor () -> Void)?

  init(
    household: Household,
    viewer: Viewer,
    task: TaskItem?,
    list: Person,
    onClose: @escaping @MainActor () -> Void
  ) {
    self.household = household
    self.viewer = viewer
    self.task = task
    original = task.map(TaskDraft.init) ?? TaskDraft(list: list)
    draft = original
    savedPhoto = task?.photo
    self.onClose = onClose
  }

  public var isNew: Bool { task == nil }

  // Whether saving assigns the task to the other person.
  public var assigns: Bool {
    draft.list != viewer.person && (isNew || draft.list != original.list)
  }

  // Whether the task may go on either list: a new one, or an open one on the person's own.
  public var canChooseList: Bool {
    guard let task else { return true }
    return task.access(for: viewer.person) == .manage && !task.isCompleted
  }

  public var lists: [PersonChoice] { viewer.lists }

  // Whose list the task goes on, as the form names it.
  public var listLabel: String { viewer.label(of: draft.list) }

  // Who assigned the task to the person, or nil when nobody did.
  public var assigner: String? {
    guard let assigner = task?.assignedBy, assigner != viewer.person else { return nil }
    return viewer.names[assigner]
  }

  // Whether the task can be hidden from the other person: only one on the person's own list that
  // nobody assigned.
  public var canBePrivate: Bool { draft.list == viewer.person && task?.assignedBy == nil }

  public var otherName: String { viewer.names[viewer.person.other] }

  // Whether the person assigned the task, so deleting it withdraws it from the other person's list.
  public var isWithdrawable: Bool { task?.access(for: viewer.person) == .correct }

  public var hasDueDate: Bool {
    get { draft.due != nil }
    set {
      guard newValue != hasDueDate else { return }
      draft.due = newValue ? .day(Day(household.now, in: household.calendar)) : nil
    }
  }

  public var hasDueTime: Bool {
    get { draft.hasDueTime }
    set {
      guard newValue != hasDueTime else { return }
      draft.due = newValue ? Due(at: suggestedTime) : .day(Day(dueDate, in: household.calendar))
    }
  }

  // The due date and any time, as the pickers show and set them.
  public var dueDate: Date {
    get { draft.due?.date(in: household.calendar) ?? household.now }
    set { draft.due = hasDueTime ? Due(at: newValue) : .day(Day(newValue, in: household.calendar)) }
  }

  // The time a date gets at first: the next hour of today, or 9:00 AM of another day.
  private var suggestedTime: Date {
    let (now, calendar) = (household.now, household.calendar)
    let today = calendar.isDate(dueDate, inSameDayAs: now)
    let hour = today ? calendar.component(.hour, from: now) + 1 : 9
    // The last hour of the day has no next one.
    let time = hour < 24 ? (hour: hour, minute: 0) : (hour: 23, minute: 59)
    return calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: dueDate)
      ?? dueDate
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
      draft.notifyAt.map { Date(timeIntervalSince1970: Double($0) / 1000) } ?? household.now
    }
    set { draft.notifyAt = Int(newValue.timeIntervalSince1970 * 1000) }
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

  // Follows the photo of the task being edited as `find` has it now, since one can arrive from the
  // server, or change on another phone, while the form is open.
  func followPhoto(_ find: (UUID) -> TaskItem?) {
    guard let task, let now = find(task.id) else { return }
    savedPhoto = now.photo
  }

  // Whether closing the form would lose something, as a picture that is still being read.
  public var hasChanges: Bool { draft != original || isOpeningPhoto }

  public var canSave: Bool { draft.hasValidTitle && draft.hasValidNote && !isOpeningPhoto }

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

  // Deletes the task being edited, or withdraws it.
  public func delete() {
    guard let task else { return }
    finish { try household.delete(task.id) }
  }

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
