import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync
import Observation

// The person's notifications on this phone. The server sends them, so each time the app opens it
// tells the server where they go. The app also does what their buttons say, keeps the count on its
// icon, and clears the ones whose task no longer calls for anything.
@MainActor
@Observable
public final class NotificationsModel {
  // Where the server's pushes reach this build.
  public struct Target: Equatable, Sendable {
    let environment: PushEnvironment
    // The bundle ID.
    let topic: String

    init(environment: PushEnvironment, topic: String) {
      self.environment = environment
      self.topic = topic
    }

    public init(_ configuration: AppConfiguration) {
      self.init(environment: configuration.pushEnvironment, topic: configuration.bundleID)
    }
  }

  // What the server is to know of this phone.
  private struct Device: Equatable {
    let install: UUID
    let person: Person
    // Nil when nothing is to come here, as with notifications off.
    let registration: DeviceRegistration?
  }

  // The wait between tries at telling the server.
  static let retry = Duration.seconds(30)

  // Nil until iOS has said.
  public private(set) var permission: NotificationPermission?
  private let household: Household
  private let sync: SyncModel
  private let request: ServerRequest
  private let system: any NotificationSystem
  private let target: Target
  private let reporter: any SyncReporter
  private let sleeper: any SyncSleeper
  @ObservationIgnored private var isActive = false
  // Whether the phone is changing hands, when it tells the server nothing but that.
  @ObservationIgnored private var isChangingHands = false
  // Apple's latest token for this install, in hexadecimal.
  @ObservationIgnored private var token: String?
  // The look at the permission as the app opens, and any question to the person, which tests wait
  // on.
  @ObservationIgnored private(set) var opening: Task<Void, Never>?
  // What the server has been told since the app opened, and what it is being told.
  @ObservationIgnored private var told: Device?
  @ObservationIgnored private var telling: (device: Device, task: Task<Void, Never>)?
  // The tries under way, which tests wait on.
  var registering: Task<Void, Never>? { telling?.task }
  // The latest request, which the next one waits for, so the server gets them in order.
  @ObservationIgnored private var lastRequest: Task<ServerRequest.Failure?, Never>?
  // Problems already reported, which this launch doesn't report again.
  @ObservationIgnored private var reported: Set<SyncProblem> = []
  // The latest change to the icon's count and Notification Center, which run one after another and
  // tests wait on.
  @ObservationIgnored private(set) var tidying: Task<Void, Never>?
  @ObservationIgnored private var observation: AnyDatabaseCancellable?
  // The tasks on the person's list, as it last changed.
  @ObservationIgnored private var listed: Set<UUID> = []

  init(
    household: Household,
    sync: SyncModel,
    request: ServerRequest,
    system: any NotificationSystem,
    target: Target,
    reporter: any SyncReporter,
    sleeper: any SyncSleeper
  ) {
    self.household = household
    self.sync = sync
    self.request = request
    self.system = system
    self.target = target
    self.reporter = reporter
    self.sleeper = sleeper
    observation = household.store.observe(
      { db in
        guard let person = try Household.person(db) else { return nil as TaskList? }
        return try household.list(of: person, in: db)
      },
      onError: { [weak self] error in self?.report(error) },
      onChange: { [weak self] list in self?.listChanged(list) }
    )
  }

  // Follows whether the app is active. Each time it opens, it reads the permission, which the person
  // can change in iOS's Settings, and tells the server of this phone again.
  func setActive(_ active: Bool) {
    guard active != isActive else { return }
    isActive = active
    guard active else {
      stopTelling()
      return
    }
    told = nil
    open()
  }

  // Someone chose who uses the phone, or it changed hands.
  func personChanged() { open() }

  // Clears every notification that Notification Center still shows.
  func clear() { tidy(clearsAll: true) }

  // The day, or the phone's time zone, may have changed.
  public func timeChanged() {
    tidy()
    tellServer()
  }

  public func received(token: Data) {
    self.token =
      token.map { byte in (byte < 16 ? "0" : "") + String(byte, radix: 16) }.joined()
    tellServer()
  }

  // iOS couldn't get a token, as without a network. The app asks again when it next opens.
  public func tokenFailed(_ error: any Error) {
    let isExpected = (error as? URLError) != nil
    if !isExpected { report(error) }
  }

  private func open() {
    guard isActive, opening == nil else { return }
    opening = Task { [weak self] in
      await self?.settlePermission()
      self?.opening = nil
    }
  }

  // Reads the permission, and has iOS ask for it once someone has chosen who uses the phone.
  private func settlePermission() async {
    permission = await system.permission()
    if permission == .undecided, currentDevice(with: nil) != nil {
      do {
        try await system.requestPermission()
      } catch {
        report(error)
      }
      permission = await system.permission()
    }
    if permission == .allowed { system.requestToken() }
    tellServer()
    tidy()
  }

  // This phone, by its ID and person, or nil before anyone has chosen who uses it.
  private func currentDevice(with registration: DeviceRegistration?) -> Device? {
    do {
      return try household.store.read { db in
        guard let install = try SyncState.fetch(db)?.phoneID,
          let person = try Household.person(db)
        else { return nil }
        return Device(install: install, person: person, registration: registration)
      }
    } catch {
      report(error)
      return nil
    }
  }

  // Tells the server where the person's notifications go, or that none come here, unless it knows.
  private func tellServer() {
    guard isActive, !isChangingHands else { return }
    let registration: DeviceRegistration?
    switch permission {
    case .allowed:
      guard let token else { return }
      registration = DeviceRegistration(
        token: token,
        environment: target.environment,
        topic: target.topic,
        timeZone: household.calendar.timeZone.identifier
      )
    case .denied: registration = nil
    case .undecided, nil: return
    }
    guard let device = currentDevice(with: registration), device != told,
      device != telling?.device
    else { return }
    stopTelling()
    telling = (device, Task { [weak self] in await self?.tell(device) })
  }

  // Stops trying to tell the server, though a request on its way still ends.
  private func stopTelling() {
    telling?.task.cancel()
    telling = nil
  }

  private func tell(_ device: Device) async {
    while !Task.isCancelled {
      do throws(ServerRequest.Failure) {
        try await send(device)
        break
      } catch {
        // Another try soon would be refused too.
        if case .unreachable(let problem?) = error {
          report(problem)
          break
        }
        if error == .updateRequired { break }
      }
      do {
        try await sleeper.sleep(for: Self.retry)
      } catch {
        // Cancelled, as when the person leaves the app.
        return
      }
    }
    if !Task.isCancelled { telling = nil }
  }

  // Sends a request in a task of its own, which nothing cancels, since one that is dropped may
  // still reach the server, after the next.
  private func send(_ device: Device) async throws(ServerRequest.Failure) {
    let sending = Task { [request, lastRequest] () -> ServerRequest.Failure? in
      _ = await lastRequest?.value
      do throws(ServerRequest.Failure) {
        try await request.setDevice(device.install, of: device.person, to: device.registration)
        return nil
      } catch {
        return error
      }
    }
    lastRequest = sending
    if let failure = await sending.value { throw failure }
    told = device
  }

  // Has the server send nothing more here, and clears what it sent, before the phone becomes someone
  // else's. Until `changeEnded`, it tells the server nothing else.
  func leave() async throws {
    isChangingHands = true
    stopTelling()
    guard let device = currentDevice(with: nil) else { return }
    try await send(device)
    clear()
    await tidying?.value
  }

  // The phone changed hands, or stays its person's after all.
  func changeEnded() {
    isChangingHands = false
    told = nil
    tellServer()
  }

  // Does what a notification's button says, and sends it in the time iOS gives. An edit that
  // doesn't get through goes when iOS next gives the app time with a network, or once it opens.
  public func perform(
    _ action: NotificationAction,
    on task: UUID,
    turn: PushTurn? = nil
  ) async {
    do {
      // A task that is done, gone, or on the other list, as far as this phone knows, may be back by now,
      // as when the other person deleted it and then put it back. So the phone syncs before it gives up.
      if try !household.perform(action, on: task, turn: turn) {
        _ = await sendWaiting(inBackgroundTask: false)
        try household.perform(action, on: task, turn: turn, wasHeld: true)
      }
    } catch {
      report(error)
      return
    }
    tidy()
    _ = await sendWaiting(inBackgroundTask: false)
  }

  // Does what buttons said before the app could open its database, as of when each was pressed.
  func perform(_ held: [HeldAction]) {
    guard !held.isEmpty else { return }
    for press in held {
      do {
        try household.perform(press.action, on: press.task, turn: press.turn, at: press.time)
      } catch {
        report(error)
      }
    }
    tidy()
  }

  // Sends the edits that wait, and leaves iOS asked for more time when some still do. Returns
  // whether all got through.
  public func sendWaiting(inBackgroundTask: Bool) async -> Bool {
    // Asked for at once, since iOS can suspend the app as soon as this time is up.
    let asking = Task { [system] in try await system.requestSendingTime() }
    let isSent = await sync.sendEverything(inBackgroundTask: inBackgroundTask)
    // iOS can suspend the app once this returns.
    await tidying?.value
    do {
      try await asking.value
    } catch {
      report(error)
    }
    if isSent || sync.status == .updateRequired { system.cancelSendingTime() }
    return isSent
  }

  // Whether to show a notification that arrives while the app is open. One can be late, as when the
  // edit that finished its task hasn't synced.
  public func shows(_ content: NotificationContent?) -> Bool {
    guard let content else { return false }
    do {
      return try household.store.read { db in try household.isCurrent(content, in: db) }
    } catch {
      report(error)
      return true
    }
  }

  // The other person can take a task and hide it, which leaves the phone nothing to tell it from one
  // that is still to arrive, so this says which have gone.
  private func listChanged(_ list: TaskList?) {
    let before = listed
    listed = Set(list?.all.map(\.id) ?? [])
    tidy(without: before.subtracting(listed))
  }

  // Gives the icon the count from the phone's own copy, and clears the notifications whose task no
  // longer calls for anything, such as those that have just `left` the person's list, or all of them.
  private func tidy(without left: Set<UUID> = [], clearsAll: Bool = false) {
    tidying = Task { [weak self, tidying] in
      await tidying?.value
      await self?.tidyNow(without: left, clearsAll: clearsAll)
    }
  }

  private func tidyNow(without left: Set<UUID>, clearsAll: Bool) async {
    let delivered = await system.delivered()
    if permission == nil { permission = await system.permission() }
    do {
      let (stale, count) = try household.store.read { db in
        let stale = try delivered.filter {
          try clearsAll || !household.isCurrent($0.content, without: left, in: db)
        }
        return (stale, try household.dueCount(in: db))
      }
      if !stale.isEmpty { system.remove(stale) }
      if permission == .allowed { try await system.setBadge(count) }
    } catch {
      report(error)
    }
  }

  private func report(_ error: any Error) {
    report(.failure(error.reportedName))
  }

  private func report(_ problem: SyncProblem) {
    guard reported.insert(problem).inserted else { return }
    reporter.report(problem)
  }
}
