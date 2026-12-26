import BackgroundTasks
import HoneydoKit
import UIKit
import UserNotifications

// iOS's own notifications, for `NotificationsModel`.
final class SystemNotifications: NotificationSystem {
  // The background task that sends the edits that wait, which Info.plist permits.
  nonisolated static let sendingTask = "\(Bundle.main.bundleIdentifier ?? "").sending"

  private var center: UNUserNotificationCenter { .current() }

  func permission() async -> NotificationPermission {
    switch await center.notificationSettings().authorizationStatus {
    case .notDetermined: .undecided
    case .authorized, .provisional, .ephemeral: .allowed
    case .denied: .denied
    @unknown default: .denied
    }
  }

  func requestPermission() async throws {
    _ = try await center.requestAuthorization(options: [.alert, .badge, .sound])
  }

  func requestToken() { UIApplication.shared.registerForRemoteNotifications() }

  func setBadge(_ count: Int) async throws { try await center.setBadgeCount(count) }

  func delivered() async -> [DeliveredNotification] {
    await center.deliveredNotifications()
      .compactMap { notification in
        let request = notification.request
        guard let content = NotificationContent(request.content) else { return nil }
        return DeliveredNotification(id: request.identifier, content: content)
      }
  }

  func remove(_ notifications: [DeliveredNotification]) {
    center.removeDeliveredNotifications(withIdentifiers: notifications.map(\.id))
  }

  func requestSendingTime() async throws { try await Self.submitSendingTask() }

  func cancelSendingTime() {
    BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.sendingTask)
  }

  // Off the main thread, which submitting can hold up.
  @concurrent private static func submitSendingTask() async throws {
    let request = BGProcessingTaskRequest(identifier: Self.sendingTask)
    request.requiresNetworkConnectivity = true
    do {
      try await BGTaskScheduler.shared.submitTaskRequest(request)
    } catch let error as BGTaskScheduler.Error where error.code == .unavailable {
      // The Simulator, or a phone whose person has turned off Background App Refresh. The edits go
      // when the app next opens.
    }
  }
}
