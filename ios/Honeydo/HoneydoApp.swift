import AppSyncPhone
import HoneydoKit
import SwiftUI

@main
struct HoneydoApp: App {
  @UIApplicationDelegateAdaptor private var delegate: AppDelegate

  var body: some Scene {
    WindowGroup {
      RootView(launch: delegate.launch)
    }
  }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
  // What the app shows, made as it launches, before any scene reads it.
  private(set) lazy var launch = Self.start()

  // The app starts here rather than in HoneydoApp.init, where UIApplication doesn't exist yet and
  // Sentry can't tell that iOS launched the app in the background.
  func application(
    _ application: UIApplication,
    willFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
  ) -> Bool {
    _ = launch
    return true
  }

  private static func start() -> Launch {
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
    do {
      let directory = URL.applicationSupportDirectory.appending(path: "Database")
      let household = try test.openHousehold(
        in: directory,
        device: UIDevice.current.identifierForVendor
      )
      return .ready(
        AppModel(
          household: household,
          server: server,
          transport: test.transport,
          reporter: reporter,
          samplePicture: test.samplePicture
        )
      )
    } catch {
      reporter.reportLaunchFailure(error)
      return .failed(error.localizedDescription)
    }
  }
}

// What the app has to show once it starts: the household on its local database, which syncs, or why
// that database didn't open.
enum Launch {
  case ready(AppModel)
  case failed(String)
}
