import AppSyncPhone
import Foundation
import HoneydoSync
import Observation

// Settings, which changes who uses this phone, to correct a wrong pick.
@MainActor
@Observable
public final class SettingsModel: Identifiable {
  public let choices: [PersonChoice]
  // Who uses the phone.
  private(set) var person: Person
  // Who is to use it, while it changes hands.
  private(set) var next: Person?
  public var failure: String?
  private let names: PersonNames
  private let engine: SyncEngine
  // The change under way, which tests wait on.
  @ObservationIgnored private(set) var change: Task<Void, Never>?

  init(viewer: Viewer, engine: SyncEngine) {
    names = viewer.names
    choices = viewer.names.choices
    person = viewer.person
    self.engine = engine
  }

  public var isChanging: Bool { next != nil }

  // The choice that shows, which picking another changes.
  public var selection: Person {
    get { next ?? person }
    set { choose(newValue) }
  }

  // Makes the phone someone else's. It first sends everything it holds, then deletes it, and pulls
  // the other person's tasks from the beginning. Until then nothing changes.
  private func choose(_ person: Person) {
    guard !isChanging, person != self.person else { return }
    next = person
    change = Task { [engine] in
      do {
        try await engine.change(to: person.id)
        self.person = person
      } catch PhoneStore.Failure.unsynced {
        failure = """
          This phone is still \(names[self.person])'s, since it has to sync everything first. Check \
          your connection, then try again.
          """
      } catch {
        failure = error.localizedDescription
      }
      next = nil
    }
  }
}
