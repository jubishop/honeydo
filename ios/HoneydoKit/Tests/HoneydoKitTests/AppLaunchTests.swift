import AppSync
import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync
import Testing

@testable import HoneydoKit

// A launch before the phone's first unlock after a restart, when iOS can't read the database, and one
// whose database is damaged.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct AppLaunchTests {
  // Runs `body` with Alex's phone, which has restarted and not been unlocked since.
  private func withLockedPhone(
    _ body: @MainActor (RestartedPhone) async throws -> Void
  ) async throws {
    let allowed = FakeNotificationSystem(.allowed)
    try await withApp(of: .owner, notifications: allowed) { app in
      try app.household.receiveAssigned("Pick up the cake")
      let phone = RestartedPhone(app)
      defer { phone.removeFile() }
      try await body(phone)
    }
  }

  @Test func theListsOpenOnceThePhoneIsUnlocked() async throws {
    try await withLockedPhone { phone in
      let launch = phone.launch()
      #expect(launch.isLocked)
      phone.database = .readable
      await launch.unlocked()
      #expect(launch.app === phone.app.model)
      #expect(phone.failures.isEmpty && phone.app.reporter.reported.isEmpty)
    }
  }

  // The app was suspended as the phone was unlocked, so nothing told it.
  @Test func theListsOpenWhenThePersonOpensTheApp() async throws {
    try await withLockedPhone { phone in
      let launch = phone.launch()
      phone.database = .readable
      launch.open(inFront: true)
      #expect(launch.app === phone.app.model)
      #expect(phone.failures.isEmpty && phone.app.reporter.reported.isEmpty)
    }
  }

  @Test func aButtonsEditIsMadeAndSentOnceThePhoneIsUnlocked() async throws {
    try await withLockedPhone { phone in
      let household = phone.app.household
      let launch = phone.launch()
      await launch.perform(.done, on: try household.task("Pick up the cake").id)
      #expect(try household.open(.owner) == ["Pick up the cake"])
      // In case iOS suspends the app before the phone is unlocked.
      #expect(phone.app.notifications.hasSendingRequest)

      phone.database = .readable
      await launch.unlocked()
      #expect(try household.completed(.owner) == ["Pick up the cake"])
      #expect(try household.store.read(Outbox.summary).pendingEdits == 0)
      #expect(!phone.app.notifications.hasSendingRequest)
      #expect(phone.failures.isEmpty && phone.app.reporter.reported.isEmpty)
    }
  }

  // iOS ended the app first, so the next launch finds the button, once.
  @Test func aButtonsEditOutlivesTheApp() async throws {
    try await withLockedPhone { phone in
      let household = phone.app.household
      let task = try household.task("Pick up the cake").id
      await phone.launch().perform(.done, on: task)
      phone.database = .readable
      #expect(phone.launch().app != nil)
      #expect(try household.completed(.owner) == ["Pick up the cake"])
      try household.setCompleted(task, false)
      #expect(phone.launch().app != nil)
      #expect(try household.open(.owner) == ["Pick up the cake"])
      #expect(phone.app.reporter.reported.isEmpty)
    }
  }

  // The server reminds the person late of a snooze that was set before its time, but not after.
  @Test func aSnoozeCountsFromWhenItsButtonWasPressed() async throws {
    try await withLockedPhone { phone in
      let household = phone.app.household
      let launch = phone.launch()
      await launch.perform(.inAnHour, on: try household.task("Pick up the cake").id)
      phone.app.time.advance(by: 3 * hour)
      phone.database = .readable
      launch.open(inFront: true)
      let snoozed = try household.record("Pick up the cake").fields[.snoozedUntil]
      #expect(snoozed?.value == .integer(milliseconds(noon + hour)))
      #expect(snoozed?.clock.time == milliseconds(noon))
    }
  }

  @Test func aTapOpensItsTaskOnceTheListsOpen() async throws {
    try await withLockedPhone { phone in
      let launch = phone.launch()
      let task = UUID()
      launch.openTask(task)
      #expect(launch.isLocked)
      phone.database = .readable
      launch.open(inFront: true)
      #expect(launch.app?.tapped == task)
    }
  }

  @Test func theBackgroundTaskAsksForMoreTimeUntilThePhoneIsUnlocked() async throws {
    try await withLockedPhone { phone in
      let household = phone.app.household
      try household.setCompleted(try household.task("Pick up the cake").id, true)
      let launch = phone.launch()
      #expect(await !launch.sendWaiting())
      #expect(phone.app.notifications.hasSendingRequest)
      phone.database = .readable
      #expect(await launch.sendWaiting())
      #expect(try household.store.read(Outbox.summary).pendingEdits == 0)
      #expect(!phone.app.notifications.hasSendingRequest)
    }
  }

  @Test func aDamagedDatabaseFailsTheLaunchAndIsReported() async throws {
    try await withLockedPhone { phone in
      phone.database = .damaged
      let launch = phone.launch()
      #expect(launch.hasFailed)
      launch.open(inFront: true)
      await launch.unlocked()
      #expect(launch.hasFailed)
      #expect(phone.failures.map(\.resultCode) == [.SQLITE_CORRUPT])
    }
  }

  // The phone is unlocked by the time that a person sees the app, so something else is wrong.
  @Test func aDatabaseThatStaysUnreadableFailsTheLaunchAndIsReported() async throws {
    try await withLockedPhone { phone in
      let launch = phone.launch()
      launch.open(inFront: true)
      #expect(launch.hasFailed)
      #expect(phone.failures.map(\.resultCode) == [.SQLITE_AUTH])
    }
  }
}

// A phone whose app iOS launches again and again, always with the same model once the database opens.
@MainActor
private final class RestartedPhone {
  enum Database {
    // SQLite says so of a file that iOS keeps from the app until the first unlock.
    case locked
    case readable
    case damaged
  }

  let app: TestApp
  var database = Database.locked
  // What failed launches reported.
  private(set) var failures: [DatabaseError] = []
  private let file = URL.temporaryDirectory.appending(path: "HeldActions-\(UUID().uuidString)")

  init(_ app: TestApp) { self.app = app }

  func launch() -> AppLaunch {
    AppLaunch(
      holdingActionsIn: file,
      notifications: app.notifications,
      reporter: app.reporter,
      time: app.time.source,
      onFailure: { [self] error in
        if let error = error as? DatabaseError { failures.append(error) }
      },
      openApp: { [self] in
        switch database {
        case .locked: throw DatabaseError(resultCode: .SQLITE_AUTH)
        case .readable: return app.model
        case .damaged: throw DatabaseError(resultCode: .SQLITE_CORRUPT)
        }
      }
    )
  }

  func removeFile() {
    guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else { return }
    do {
      try FileManager.default.removeItem(at: file)
    } catch {
      Issue.record(error, "Could not remove \(file)")
    }
  }
}

extension AppLaunch {
  fileprivate var isLocked: Bool {
    guard case .locked = state else { return false }
    return true
  }

  fileprivate var hasFailed: Bool {
    guard case .failed = state else { return false }
    return true
  }
}
