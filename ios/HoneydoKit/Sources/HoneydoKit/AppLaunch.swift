import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync
import Observation

// The app from the moment iOS launches it, which can be in the background before the phone's first
// unlock after a restart, when nothing can read the database. The app then opens its database once
// it can, and keeps what notifications' buttons ask until it has.
@MainActor
@Observable
public final class AppLaunch {
  public enum State {
    // The phone hasn't been unlocked since it restarted.
    case locked
    case ready(AppModel)
    // Why the database didn't open.
    case failed(String)
  }

  public private(set) var state = State.locked
  private let notifications: any NotificationSystem
  private let reporter: any SyncReporter
  private let time: TimeSource
  private let onFailure: (any Error) -> Void
  private let openApp: () throws -> AppModel
  // The buttons that wait for the database.
  @ObservationIgnored private var held: HeldActions
  // The task of a notification that the person tapped before the database opened.
  @ObservationIgnored private var tapped: UUID?

  // Opens the app with `openApp`, which throws when the database doesn't open. `onFailure` gets why
  // it never will. `file` keeps the buttons that wait.
  public init(
    holdingActionsIn file: URL,
    notifications: any NotificationSystem,
    reporter: any SyncReporter,
    time: TimeSource = .system,
    onFailure: @escaping (any Error) -> Void,
    openApp: @escaping () throws -> AppModel
  ) {
    held = HeldActions(file: file)
    self.notifications = notifications
    self.reporter = reporter
    self.time = time
    self.onFailure = onFailure
    self.openApp = openApp
    do {
      try held.load()
    } catch {
      report(error)
    }
    open()
  }

  // Nil until the database opens.
  public var app: AppModel? {
    guard case .ready(let app) = state else { return nil }
    return app
  }

  // Tries the database again, unless it has opened or failed. SQLite says that it isn't authorized to
  // read it before the first unlock, which the app waits for. Nobody can have the app in front of them
  // until then, so there it means that something else is wrong.
  public func open(inFront: Bool = false) {
    guard case .locked = state else { return }
    let app: AppModel
    do {
      app = try openApp()
    } catch DatabaseError.SQLITE_AUTH where !inFront {
      return
    } catch {
      onFailure(error)
      state = .failed(error.localizedDescription)
      return
    }
    app.notifications.perform(held.actions)
    do {
      try held.removeAll()
    } catch {
      report(error)
    }
    if let tapped { app.openTask(tapped) }
    state = .ready(app)
  }

  // The phone was unlocked, for the first time since it restarted or any other. This returns once the
  // edits of the buttons that waited are sent, since iOS can suspend the app then.
  public func unlocked() async {
    let sends = !held.actions.isEmpty
    open()
    if sends, let app { _ = await app.notifications.sendWaiting(inBackgroundTask: false) }
  }

  // Opens the task of a notification that the person tapped.
  public func openTask(_ id: UUID) {
    open()
    if let app { app.openTask(id) } else { tapped = id }
  }

  // Does what a notification's button says, or keeps it until the database opens. iOS clears the
  // notification either way.
  public func perform(
    _ action: NotificationAction,
    on task: UUID,
    turn: PushTurn? = nil
  ) async {
    open()
    if let app {
      await app.notifications.perform(action, on: task, turn: turn)
      return
    }
    do {
      try held.add(HeldAction(action: action, task: task, turn: turn, time: time.now()))
    } catch {
      report(error)
    }
    await requestSendingTime()
  }

  // Sends the edits that wait, in a background task that iOS gave the app for it. Returns whether all
  // got through.
  public func sendWaiting() async -> Bool {
    open()
    if let app { return await app.notifications.sendWaiting(inBackgroundTask: true) }
    if case .locked = state { await requestSendingTime() }
    return false
  }

  // Asks iOS for time later, by when the phone may be unlocked.
  private func requestSendingTime() async {
    do {
      try await notifications.requestSendingTime()
    } catch {
      report(error)
    }
  }

  private func report(_ error: any Error) {
    reporter.report(.failure(error.reportedName))
  }
}
