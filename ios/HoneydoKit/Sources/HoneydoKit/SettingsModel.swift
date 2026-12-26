import AppSyncPhone
import Foundation
import HoneydoSync
import Observation

// Settings, which changes who uses this phone, to correct a wrong pick, says when notifications are
// off, and opens the Send Feedback form.
@MainActor
@Observable
public final class SettingsModel: Identifiable {
  public let choices: [PersonChoice]
  // Who uses the phone.
  private(set) var person: Person
  // Who is to use it, while it changes hands.
  private(set) var next: Person?
  public var failure: String?
  // The Send Feedback form, while it is open.
  public var feedback: FeedbackModel?
  private let names: PersonNames
  private let engine: SyncEngine
  private let notifications: NotificationsModel
  private let feedbackSender: (any FeedbackSender)?
  // The change under way, which tests wait on.
  @ObservationIgnored private(set) var change: Task<Void, Never>?

  init(
    viewer: Viewer,
    engine: SyncEngine,
    notifications: NotificationsModel,
    feedbackSender: (any FeedbackSender)?
  ) {
    names = viewer.names
    choices = viewer.names.choices
    person = viewer.person
    self.engine = engine
    self.notifications = notifications
    self.feedbackSender = feedbackSender
  }

  // Whether the person has turned notifications off, which only iOS's own Settings turns on again.
  public var hasNotificationsOff: Bool { notifications.permission == .denied }

  public var isChanging: Bool { next != nil }

  public func openFeedback() {
    guard feedback == nil else { return }
    feedback = FeedbackModel(sender: feedbackSender)
  }

  // The choice that shows, which picking another changes.
  public var selection: Person {
    get { next ?? person }
    set { choose(newValue) }
  }

  // Makes the phone someone else's. It first sends everything it holds and has the server send the
  // person's notifications here no more, then deletes what it holds, and pulls the other person's
  // tasks from the beginning. Until then nothing changes.
  private func choose(_ person: Person) {
    guard !isChanging, person != self.person else { return }
    next = person
    change = Task { [engine, notifications] in
      var isChanged = false
      do {
        try await engine.change(to: person.id) { try await notifications.leave() }
        self.person = person
        isChanged = true
      } catch PhoneStore.Failure.unsynced, is ServerRequest.Failure {
        failure = """
          This phone is still \(names[self.person])'s, since it has to sync everything first. Check \
          your connection, then try again.
          """
      } catch {
        failure = error.localizedDescription
      }
      notifications.changeEnded()
      next = nil
      guard isChanged else { return }
      // One already on its way to the person before can still have arrived.
      _ = await engine.sync()
      notifications.clear()
    }
  }
}
