import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync
import Observation

// The app's state at the top: the names of the household's two people, which of them uses this
// phone, and whether the server still serves this build. It syncs while the app is in front.
@MainActor
@Observable
public final class AppModel {
  public enum Phase: Equatable {
    case loading
    // First launch, before the server has told the names, and why once a try has failed.
    case naming(NamingProblem?)
    // Nobody has chosen which of the two people uses this phone.
    case choosing(PersonNames)
    case chosen(Viewer)
    // The server no longer serves this build, so nothing syncs until the app is updated.
    case updateRequired
    case failed(String)
  }

  public enum NamingProblem: Equatable, Sendable {
    // The phone has no network connection.
    case offline
    case unreachable
  }

  // What the phone's database says of the two people.
  private struct People: Equatable, Sendable {
    let names: PersonNames?
    let user: Person?

    init(_ db: Database) throws {
      names = try PersonNames.fetch(db)
      user = try Household.person(db)
    }
  }

  private enum Opening {
    case loading
    case open(People)
    case failed(String)
  }

  // The wait between tries at the names on a phone that has none.
  static let namesRetry = Duration.seconds(5)

  public let household: Household
  public let sync: SyncModel
  public let photos: TaskPhotos
  public var failure: String?
  // Settings, while it is open.
  public var settings: SettingsModel?
  public let notifications: NotificationsModel
  // The task whose notification the person tapped, until its list opens it.
  public var tapped: UUID?
  private var opening = Opening.loading
  // What stopped the last try at the names, or nil once one got through.
  private var namesFailure: ServerRequest.Failure?
  private let engine: SyncEngine
  private let request: ServerRequest
  private let reporter: any SyncReporter
  // Where the Send Feedback form sends, or nil in a build that sends none.
  private let feedback: (any FeedbackSender)?
  private let onPerson: @MainActor (Person) -> Void
  private let sleeper: any SyncSleeper
  // Whether the server has told the names since the app launched.
  @ObservationIgnored private var knowsNames = false
  // The try at the names under way, which tests wait on.
  @ObservationIgnored private(set) var asking: Task<Void, Never>?
  // Problems already reported, which this launch doesn't report again.
  @ObservationIgnored private var reported: Set<SyncProblem> = []
  @ObservationIgnored private var observation: AnyDatabaseCancellable?
  @ObservationIgnored private var completedRepeats: AnyDatabaseCancellable?
  @ObservationIgnored private var unsettledProjects: AnyDatabaseCancellable?
  @ObservationIgnored private var unsettledChains: AnyDatabaseCancellable?
  @ObservationIgnored private var owedEntries: AnyDatabaseCancellable?

  // Tests set what sync and the tries at the names wait by. `samplePicture` takes the place of the
  // photo library. `onPerson` gets whoever uses the phone, at launch and whenever that changes.
  public convenience init(
    household: Household,
    server: SyncServer,
    transport: any HTTPTransport,
    notifications: any NotificationSystem,
    target: NotificationsModel.Target,
    reporter: any SyncReporter,
    feedback: (any FeedbackSender)?,
    samplePicture: Data?,
    onPerson: @escaping @MainActor (Person) -> Void
  ) {
    let engine = SyncEngine(
      store: household.store,
      server: server,
      transport: transport,
      reporter: reporter
    )
    self.init(
      household: household,
      engine: engine,
      sync: SyncModel(store: household.store, engine: engine),
      request: ServerRequest(server: server, transport: transport),
      notifications: notifications,
      target: target,
      reporter: reporter,
      feedback: feedback,
      samplePicture: samplePicture,
      onPerson: onPerson
    )
  }

  init(
    household: Household,
    engine: SyncEngine,
    sync: SyncModel,
    request: ServerRequest,
    notifications: any NotificationSystem,
    target: NotificationsModel.Target,
    reporter: any SyncReporter,
    feedback: (any FeedbackSender)? = nil,
    sleeper: any SyncSleeper = TaskSleeper(),
    samplePicture: Data? = nil,
    onPerson: @escaping @MainActor (Person) -> Void = { _ in }
  ) {
    self.household = household
    self.engine = engine
    self.sync = sync
    self.request = request
    self.reporter = reporter
    self.feedback = feedback
    self.onPerson = onPerson
    self.sleeper = sleeper
    self.notifications = NotificationsModel(
      household: household,
      sync: sync,
      request: request,
      system: notifications,
      target: target,
      reporter: reporter,
      sleeper: sleeper
    )
    photos = TaskPhotos(household: household, samplePicture: samplePicture)
    observation = household.store.observe(
      People.init,
      onError: { [weak self] error in self?.opening = .failed(error.localizedDescription) },
      onChange: { [weak self] people in self?.peopleChanged(to: people) }
    )
    completedRepeats = household.store.observe(
      Household.completedRepeats,
      onError: { [weak self] error in self?.report(error) },
      onChange: { [weak self] tasks in self?.checkOff(tasks) }
    )
    unsettledProjects = household.store.observe(
      { db in try household.unsettledProjects(in: db) },
      onError: { [weak self] error in self?.report(error) },
      onChange: { [weak self] projects in self?.settle(projects) }
    )
    unsettledChains = household.store.observe(
      { db in try household.unsettledChains(in: db) },
      onError: { [weak self] error in self?.report(error) },
      onChange: { [weak self] unsettled in
        if unsettled != nil { self?.attempt(household.settleChains) }
      }
    )
    owedEntries = household.store.observe(
      { db in try household.owedEntries(in: db) },
      onError: { [weak self] error in self?.report(error) },
      onChange: { [weak self] owed in
        if !owed.isEmpty { self?.attempt(household.makeOwedEntries) }
      }
    )
  }

  // Makes a change that nobody asked for.
  private func attempt(_ change: () throws -> Void) {
    do {
      try change()
    } catch {
      report(error)
    }
  }

  // Moves the person's repeating tasks to their next turns that something else completed as an ordinary
  // task, as an older build does.
  private func checkOff(_ completedRepeats: [UUID]) {
    if !completedRepeats.isEmpty { attempt(household.checkOffCompletedRepeats) }
  }

  // Gives the tasks of these projects the list and mark that their project has, where the two people's edits
  // left them apart, and brings back these entries.
  private func settle(_ projects: [UUID]) {
    if !projects.isEmpty { attempt(household.settleProjects) }
  }

  private func report(_ error: any Error) {
    let problem = SyncProblem.failure(error.reportedName)
    if reported.insert(problem).inserted { reporter.report(problem) }
  }

  private func peopleChanged(to people: People) {
    var before: Person?
    if case .open(let last) = opening { before = last.user }
    opening = .open(people)
    guard people.user != before else { return }
    notifications.personChanged()
    if let user = people.user { onPerson(user) }
  }

  public var phase: Phase {
    if sync.status == .updateRequired || namesFailure == .updateRequired { return .updateRequired }
    switch opening {
    case .loading: return .loading
    case .failed(let reason): return .failed(reason)
    case .open(let people):
      guard let names = people.names else { return .naming(namingProblem) }
      guard let user = people.user else { return .choosing(names) }
      return .chosen(Viewer(person: user, names: names))
    }
  }

  private var namingProblem: NamingProblem? {
    switch namesFailure {
    case nil: nil
    case .offline: .offline
    case .unreachable, .updateRequired: .unreachable
    }
  }

  // Makes the phone this person's.
  public func choose(_ choice: PersonChoice) {
    do {
      try household.choose(choice.person)
    } catch {
      failure = error.localizedDescription
    }
  }

  public func openSettings(for viewer: Viewer) {
    guard settings == nil else { return }
    settings = SettingsModel(
      viewer: viewer,
      engine: engine,
      notifications: notifications,
      feedbackSender: feedback
    )
  }

  // Opens the task of a notification that the person tapped, on its list. Settings closes for it,
  // unless the phone is changing hands or feedback is half written.
  public func openTask(_ id: UUID) {
    guard settings?.isChanging != true, settings?.feedback?.hasDraft != true else { return }
    settings = nil
    tapped = id
  }

  // Follows whether the app is active, which is when it syncs and asks for the names.
  public func setActive(_ active: Bool) {
    sync.start()
    sync.setActive(active)
    notifications.setActive(active)
    asking?.cancel()
    asking = nil
    guard active, !knowsNames else { return }
    asking = Task { [weak self] in await self?.askForNames() }
  }

  public func enterBackground() {
    setActive(false)
    sync.enterBackground()
  }

  // Asks the server for the names, which each launch does until it answers once. A phone that has
  // the last answer tries again when the app is next active, and one without goes on trying.
  private func askForNames() async {
    repeat {
      do throws(ServerRequest.Failure) {
        let names = try await request.names()
        guard !Task.isCancelled else { return }
        namesFailure = nil
        knowsNames = true
        save(names)
      } catch {
        // Leaving the app drops the request, which says nothing of the server.
        guard !Task.isCancelled else { return }
        namesFailure = error
        if case .unreachable(let problem?) = error, reported.insert(problem).inserted {
          reporter.report(problem)
        }
      }
      guard case .naming(.some) = phase else { return }
      do {
        try await sleeper.sleep(for: Self.namesRetry)
      } catch {
        // Cancelled, as when the person leaves the app.
        return
      }
    } while !Task.isCancelled
  }

  private func save(_ names: PersonNames) {
    do {
      try household.keep(names)
    } catch {
      opening = .failed(error.localizedDescription)
    }
  }
}
