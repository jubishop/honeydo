import AppTelemetry
import Foundation
import Sentry

#if canImport(UIKit)
import UIKit
#endif

// What the app tells Sentry: crashes and hangs, which the SDK catches itself, and a launch that
// can't open the database. Only a Release build on a phone reports; Dev and the Simulator never
// start Sentry. Nothing it sends names a person or a task.
public struct SentryReporter: Sendable {
  // The honeydo-ios project's DSN. It is public: every Release build contains it.
  static let dsn =
    "https://0b6e027eeb8d3b71fefc6ed60c757a69@o4508469263663104.ingest.us.sentry.io/4512666709983232"

  private let telemetry: Telemetry

  // Starts Sentry for a build that reports. Call it once, as soon as UIApplication exists, so Sentry
  // can catch a crash in the rest of launch. Any sooner, as in App.init, Sentry takes an app that iOS
  // launched in the background for one on screen, and reports fatal hangs that never happened.
  @MainActor public static func start(_ configuration: AppConfiguration) -> SentryReporter {
    #if canImport(UIKit)
    assert(
      // UIApplication.shared claims never to be nil, so only its Objective-C value can tell.
      UIApplication.value(forKey: "sharedApplication") is UIApplication,
      "Start Sentry from the app delegate, once UIApplication exists."
    )
    #endif
    #if targetEnvironment(simulator)
    return start(configuration, dsn: dsn, inSimulator: true)
    #else
    return start(configuration, dsn: dsn, inSimulator: false)
    #endif
  }

  static func start(
    _ configuration: AppConfiguration,
    dsn: String,
    inSimulator: Bool,
    configure: @escaping @Sendable (Options) -> Void = { _ in }
  ) -> SentryReporter {
    let environment: TelemetryEnvironment =
      switch configuration.variant {
      case .release where !inSimulator: .release("production")
      case .release, .dev: .development
      }
    let telemetry = Telemetry.start(
      TelemetryConfiguration(
        dsn: dsn,
        bundleID: configuration.bundleID,
        version: configuration.version,
        build: String(configuration.build),
        gitCommit: configuration.gitCommit,
        environment: environment,
        crashText: .drop
      ),
      hooks: TelemetryHooks(processBreadcrumb: scrub, configureOptions: configure)
    )
    return SentryReporter(telemetry: telemetry)
  }

  // Reports a launch that couldn't open the database, by the error's domain and code alone, since
  // its description can quote the database's contents.
  public func reportLaunchFailure(_ error: any Error) {
    guard telemetry.isReporting else { return }
    let error = error as NSError
    let detail = "\(error.domain) \(error.code)"
    let event = Event(level: .error)
    event.exceptions = [Exception(value: detail, type: "LaunchFailure")]
    event.fingerprint = ["LaunchFailure", detail]
    SentrySDK.capture(event: event)
  }

  // The breadcrumb data that can't name a task. Sentry's breadcrumbs of screens and taps also carry
  // titles and labels, which can.
  private static let breadcrumbData: Set<String> = [
    "action", "beingPresented", "charging", "connectivity", "level", "orientation",
    "parentViewController", "position", "reason", "screen", "state",
  ]

  private static func scrub(_ breadcrumb: Breadcrumb) -> Breadcrumb? {
    for key in (breadcrumb.data ?? [:]).keys where !breadcrumbData.contains(key) {
      breadcrumb.setData(value: nil, key: key)
    }
    return breadcrumb
  }
}
