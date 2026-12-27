import Foundation
import HoneydoSync
import UserNotifications

// Whether the person lets Honeydo notify them, as iOS has it.
public enum NotificationPermission: Sendable {
  // iOS hasn't asked them yet.
  case undecided
  case denied
  case allowed
}

// A notification that Notification Center still shows.
public struct DeliveredNotification: Equatable, Sendable {
  public let id: String
  let content: NotificationContent

  public init(id: String, content: NotificationContent) {
    self.id = id
    self.content = content
  }
}

// What a notification is about, as its payload says.
public struct NotificationContent: Equatable, Sendable {
  let category: PushCategory
  // The task's ID.
  public let task: UUID
  // For a repeating task, the turn it is about.
  public let turn: PushTurn?

  init(category: PushCategory, task: UUID, turn: PushTurn? = nil) {
    self.category = category
    self.task = task
    self.turn = turn
  }

  // Nil for a push of only the badge.
  public init?(_ content: UNNotificationContent) {
    guard let category = PushCategory(rawValue: content.categoryIdentifier),
      let text = content.userInfo[pushTaskKey] as? String, let task = UUID(uuidString: text)
    else { return nil }
    var turn: PushTurn?
    if let day = (content.userInfo[pushTurnKey] as? String).flatMap(Day.init),
      let written = content.userInfo[pushWrittenKey] as? Int
    {
      turn = PushTurn(day: day, written: written)
    }
    self.init(category: category, task: task, turn: turn)
  }
}

// iOS's side of notifications: the permission, Apple's token for this install, the badge, and
// Notification Center. The app wraps iOS's own, and tests use a stand-in.
@MainActor
public protocol NotificationSystem: AnyObject {
  func permission() async -> NotificationPermission
  // Shows iOS's question, and returns once the person has answered.
  func requestPermission() async throws
  // Asks Apple for this install's token, which iOS gives the app delegate for
  // `NotificationsModel.received(token:)`.
  func requestToken()
  func setBadge(_ count: Int) async throws
  func delivered() async -> [DeliveredNotification]
  func remove(_ notifications: [DeliveredNotification])
  // Asks iOS for time in the background, once there is a network, to send the edits that wait. iOS
  // may not have any to give, as where the person has turned that off.
  func requestSendingTime() async throws
  // Takes that back, once nothing waits.
  func cancelSendingTime()
}

// A button on a notification, which works without opening the app.
public enum NotificationAction: String, CaseIterable, Codable, Sendable {
  case done = "DONE"
  case inAnHour = "IN_AN_HOUR"
  case tomorrow = "TOMORROW"

  // Each runs in the background, on a locked phone too, like Reminders' own.
  fileprivate var button: UNNotificationAction {
    let (title, image) =
      switch self {
      case .done: ("Done", "checkmark")
      case .inAnHour: ("In an hour", "clock")
      case .tomorrow: ("Tomorrow at 8:00 AM", "sunrise")
      }
    return UNNotificationAction(
      identifier: rawValue,
      title: title,
      options: [],
      icon: UNNotificationActionIcon(systemImageName: image)
    )
  }
}

extension PushCategory {
  var actions: [NotificationAction] {
    switch self {
    case .reminder: [.done, .inAnHour, .tomorrow]
    case .assigned: [.done]
    case .done: []
    }
  }

  // What iOS needs at launch to show each category's buttons.
  public static var notificationCategories: Set<UNNotificationCategory> {
    Set(
      allCases.map { category in
        UNNotificationCategory(
          identifier: category.rawValue,
          actions: category.actions.map(\.button),
          intentIdentifiers: []
        )
      }
    )
  }
}
