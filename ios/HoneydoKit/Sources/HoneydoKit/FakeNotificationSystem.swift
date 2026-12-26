import Foundation

// A stand-in for iOS's notifications, for tests.
@MainActor
final class FakeNotificationSystem: NotificationSystem {
  // What the person says, or will when asked.
  enum Permission: String, Sendable {
    case allowed
    case denied
  }

  private(set) var isDecided: Bool
  var answer: Permission
  // How many times iOS asked the person.
  private(set) var asked = 0
  private(set) var tokenRequests = 0
  private(set) var badge: Int?
  // What Notification Center shows.
  var shown: [DeliveredNotification] = []
  // Runs each time the app clears some.
  var cleared: () -> Void = {}
  // Whether the app waits for time to send its edits.
  private(set) var hasSendingRequest = false

  // `isDecided` says whether iOS has asked already.
  init(_ answer: Permission, isDecided: Bool = true) {
    self.answer = answer
    self.isDecided = isDecided
  }

  func permission() async -> NotificationPermission {
    guard isDecided else { return .undecided }
    return answer == .allowed ? .allowed : .denied
  }

  func requestPermission() async throws {
    asked += 1
    isDecided = true
  }

  func requestToken() { tokenRequests += 1 }

  func setBadge(_ count: Int) async throws { badge = count }

  func delivered() async -> [DeliveredNotification] { shown }

  func remove(_ notifications: [DeliveredNotification]) {
    shown.removeAll(where: notifications.contains)
    cleared()
  }

  func requestSendingTime() async throws { hasSendingRequest = true }

  func cancelSendingTime() { hasSendingRequest = false }
}
