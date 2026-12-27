import AppSyncPhone
import BackgroundTasks
import HoneydoKit
import HoneydoSync
import SwiftUI
import UserNotifications

@main
struct HoneydoApp: App {
  @UIApplicationDelegateAdaptor private var delegate: AppDelegate

  var body: some Scene {
    WindowGroup {
      RootView(launch: delegate.launch)
    }
  }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
  // What the app shows, made as it launches, before any scene reads it.
  private(set) lazy var launch = Self.start()

  // The app starts here rather than in HoneydoApp.init, where UIApplication doesn't exist yet and
  // Sentry can't tell that iOS launched the app in the background.
  func application(
    _ application: UIApplication,
    willFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
  ) -> Bool {
    _ = launch
    // Before the phone's first unlock after a restart, the launch waits for it.
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(unlocked),
      name: UIApplication.protectedDataDidBecomeAvailableNotification,
      object: nil
    )
    // iOS hands the app a notification's tap or button as soon as launch is over.
    let center = UNUserNotificationCenter.current()
    center.delegate = self
    center.setNotificationCategories(PushCategory.notificationCategories)
    BGTaskScheduler.shared.register(
      forTaskWithIdentifier: SystemNotifications.sendingTask,
      using: .main
    ) { [weak self] task in
      MainActor.assumeIsolated { self?.sendWaiting(in: task) }
    }
    return true
  }

  @objc private func unlocked() {
    Task { await launch.unlocked() }
  }

  // Sends the edits that wait, in time that iOS gave for it.
  private func sendWaiting(in task: BGTask) {
    let sending = Task {
      let isSent = await launch.sendWaiting()
      task.setTaskCompleted(success: isSent)
    }
    task.expirationHandler = { sending.cancel() }
  }

  func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken token: Data
  ) {
    launch.app?.notifications.received(token: token)
  }

  func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: any Error
  ) {
    launch.app?.notifications.tokenFailed(error)
  }

  // A notification that arrives while the app is open. The app keeps its icon's count itself.
  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification
  ) async -> UNNotificationPresentationOptions {
    let content = NotificationContent(notification.request.content)
    return launch.app?.notifications.shows(content) == true ? [.banner, .list, .sound] : []
  }

  // A tap on a notification, or one of its buttons, which run in the background, possibly in an app
  // that iOS launched for them. This returns once their edit is sent, since iOS can suspend the app
  // then.
  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse
  ) async {
    guard let content = NotificationContent(response.notification.request.content) else { return }
    if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
      launch.openTask(content.task)
    } else if let action = NotificationAction(rawValue: response.actionIdentifier) {
      await launch.perform(action, on: content.task, turn: content.turn)
    }
  }

  private static func start() -> AppLaunch {
    let configuration: AppConfiguration
    do {
      configuration = try AppConfiguration(infoDictionary: Bundle.main.infoDictionary ?? [:])
    } catch {
      fatalError("The build's Honeydo settings are invalid: \(error)")
    }
    // Sentry starts first, so it can catch a crash in the rest of launch.
    let reporter = SentryReporter.start(configuration)
    guard let server = SyncServer(configuration: configuration) else {
      fatalError("The build's version can't name it to the server.")
    }
    let test = TestLaunch(
      environment: ProcessInfo.processInfo.environment,
      variant: configuration.variant
    )
    if !test.animates { UIView.setAnimationsEnabled(false) }
    let directory = URL.applicationSupportDirectory.appending(path: "Database")
    let notifications = test.notificationSystem ?? SystemNotifications()
    var isLocked = test.isLocked
    return AppLaunch(
      holdingActionsIn: directory.appending(path: "HeldActions.json"),
      notifications: notifications,
      reporter: reporter,
      onFailure: reporter.reportLaunchFailure
    ) {
      if isLocked {
        isLocked = false
        throw TestLaunch.lockedError
      }
      let household = try test.openHousehold(
        in: directory,
        device: UIDevice.current.identifierForVendor
      )
      let app = AppModel(
        household: household,
        server: server,
        transport: test.transport,
        notifications: notifications,
        target: NotificationsModel.Target(configuration),
        reporter: reporter,
        feedback: test.feedback(reporter.feedback),
        samplePicture: test.samplePicture,
        onPerson: { reporter.setPerson($0) }
      )
      if let task = test.tapped { app.openTask(task) }
      return app
    }
  }
}
