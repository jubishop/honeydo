import AppSyncPhone
import Foundation
import HoneydoSync
import Sentry
import Testing

@testable import HoneydoKit

// What a Release build sends Sentry, read from the envelopes the real SDK makes. The app starts the
// global SDK, so these run one at a time.
@MainActor @Suite(.serialized)
struct SentryReporterTests {
  private let capture = SentryCapture()

  private func start(
    _ variant: String = "release",
    inSimulator: Bool = false
  ) throws -> SentryReporter {
    let capture = capture
    let configuration = try AppConfiguration(infoDictionary: [
      "HoneydoVariant": variant,
      "CFBundleIdentifier": "com.artisanalsoftware.Honeydo",
      "HoneydoServerURL": "https://honeydo.test",
      "HoneydoAppKey": "secret-app-key",
      "HoneydoAPSEnvironment": "production",
      "CFBundleShortVersionString": "1.0.1",
      "CFBundleVersion": "7",
      "GitCommit": "1d852446366909f8bd7bcbfa219127ff7a27a9d4",
    ])
    return SentryReporter.start(
      configuration,
      dsn: capture.dsn,
      inSimulator: inSimulator,
      configure: { capture.configure($0) }
    )
  }

  // Each kind and detail makes its own Sentry issue.
  @Test func reportsSyncProblemsByKindAndDetail() async throws {
    defer { capture.close() }
    let reporter = try start()

    reporter.report(.refused(status: 401, code: "APP_KEY_INVALID"))
    reporter.report(.rejected(type: "task", reason: "OUTSIDE_LIMITS"))
    reporter.report(.unreadable(path: "/v1/changes"))
    reporter.report(.failure("GRDB.DatabaseError 13"))

    let events = try await capture.items(ofType: "event", count: 4)
    let prints = try events.map { try #require(try $0.json()["fingerprint"] as? [String]) }
    #expect(
      prints.sorted { $0.lexicographicallyPrecedes($1) } == [
        ["SyncFailure", "GRDB.DatabaseError 13"], ["SyncRefused", "401 APP_KEY_INVALID"],
        ["SyncRejected", "task OUTSIDE_LIMITS"], ["SyncUnreadable", "/v1/changes"],
      ]
    )
    #expect(events.allSatisfy { !$0.text.contains("secret-app-key") })
  }

  // A database error's description can quote what the database holds.
  @Test func reportsALaunchFailureByItsDomainAndCodeWithTheBuild() async throws {
    defer { capture.close() }
    let reporter = try start()

    reporter.reportLaunchFailure(
      CocoaError(.fileWriteOutOfSpace, userInfo: [NSLocalizedDescriptionKey: "Fix the gate"])
    )

    let sent = try await capture.items(ofType: "event")
    let event = try #require(sent.first)
    #expect(sent.count == 1)
    let json = try event.json()
    let exceptions = try #require(json["exception"] as? [String: Any])
    let exception = try #require((exceptions["values"] as? [[String: Any]])?.first)
    #expect(exception["type"] as? String == "LaunchFailure")
    #expect(exception["value"] as? String == "NSCocoaErrorDomain 640")
    #expect(json["fingerprint"] as? [String] == ["LaunchFailure", "NSCocoaErrorDomain 640"])
    #expect(json["release"] as? String == "com.artisanalsoftware.Honeydo@1.0.1+7")
    #expect(json["environment"] as? String == "production")
    let tags = json["tags"] as? [String: String]
    #expect(tags?["git-commit-hash"] == "1d852446366909f8bd7bcbfa219127ff7a27a9d4")
    #expect(!event.text.contains("Fix the gate"))
    #expect(!event.text.contains("secret-app-key"))
  }

  // A crash as Sentry reports it at the next launch, whose reason holds what the exception said,
  // which can name a task, after breadcrumbs of screens and taps, whose titles can too.
  @Test func reportsACrashWithoutNamingATask() async throws {
    defer { capture.close() }
    _ = try start()
    let screen = Breadcrumb(level: .info, category: "ui.lifecycle")
    screen.setData(value: "UIHostingController", key: "screen")
    screen.setData(value: "Fix the gate", key: "title")
    SentrySDK.addBreadcrumb(screen)
    let tap = Breadcrumb(level: .info, category: "touch")
    tap.setData(value: "<UIButton: Fix the gate>", key: "view")
    SentrySDK.addBreadcrumb(tap)
    let exception = Exception(value: "Fix the gate > 2 tasks", type: "NSRangeException")
    exception.mechanism = Mechanism(type: "nsexception")
    let event = Event(level: .fatal)
    event.exceptions = [exception]

    SentrySDK.capture(event: event)

    let sent = try #require(try await capture.items(ofType: "event").first)
    #expect(sent.text.contains("NSRangeException"))
    #expect(sent.text.contains("UIHostingController"))
    #expect(!sent.text.contains("Fix the gate"))
  }

  // Feedback takes breadcrumbs too, without Sentry's last look at an event.
  @Test func sendsFeedbackWithItsScreenshotsWithoutNamingATask() async throws {
    defer { capture.close() }
    let reporter = try start()
    reporter.setPerson(.second)
    let screen = Breadcrumb(level: .info, category: "ui.lifecycle")
    screen.setData(value: "UIHostingController", key: "screen")
    screen.setData(value: "Fix the gate", key: "title")
    SentrySDK.addBreadcrumb(screen)
    let sender = try #require(reporter.feedback)

    sender.send(
      Feedback(message: "The plus button is hard to find", screenshots: [Data([1, 2]), Data([3])])
    )

    let feedback = try #require(try await capture.items(ofType: "feedback").first)
    let json = try feedback.json()
    let contexts = try #require(json["contexts"] as? [String: Any])
    let context = try #require(contexts["feedback"] as? [String: Any])
    #expect(context["message"] as? String == "The plus button is hard to find")
    #expect(Set(context.keys) == ["message", "source"])
    #expect(json["user"] as? [String: String] == ["id": Person.second.id.uuidString])
    #expect(feedback.text.contains("UIHostingController"))
    #expect(!feedback.text.contains("Fix the gate"))
    let attachments = try await capture.items(ofType: "attachment", count: 2)
    #expect(attachments.map(\.payload) == [Data([1, 2]), Data([3])])
  }

  @Test(arguments: [("dev", false), ("dev", true), ("release", true)])
  func devAndSimulatorBuildsSendNothing(variant: String, inSimulator: Bool) throws {
    defer { capture.close() }
    let reporter = try start(variant, inSimulator: inSimulator)

    reporter.reportLaunchFailure(CocoaError(.fileWriteOutOfSpace))
    reporter.report(.refused(status: 401, code: nil))
    reporter.setPerson(.owner)

    #expect(reporter.feedback == nil)
    #expect(!SentrySDK.isEnabled)
    #expect(try capture.sent().isEmpty)
  }
}
