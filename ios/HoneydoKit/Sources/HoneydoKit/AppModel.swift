import AppSyncPhone
import Foundation
import GRDB
import HoneydoSync
import Observation

// One of the household's two people, with what a control that offers both calls them.
public struct PersonChoice: Identifiable, Hashable, Sendable {
  public let person: Person
  public let label: String

  public var id: Person { person }
}

// The app's state at the top: whether someone has chosen who uses this phone yet.
@MainActor
@Observable
public final class AppModel {
  public enum Phase: Equatable {
    case loading
    // First launch: nobody has chosen which of the two people uses this phone.
    case choosing
    case chosen(Person)
    case failed(String)
  }

  public let household: Household
  // Who first launch offers, by name.
  public let choices: [PersonChoice]
  public private(set) var phase = Phase.loading
  public var failure: String?
  @ObservationIgnored private var observation: AnyDatabaseCancellable?

  public init(household: Household) {
    self.household = household
    choices = Person.allCases.map { PersonChoice(person: $0, label: household.names[$0]) }
    observation = household.store.observe(
      Household.person,
      onError: { [weak self] error in self?.phase = .failed(error.localizedDescription) },
      onChange: { [weak self] person in self?.phase = person.map(Phase.chosen) ?? .choosing }
    )
  }

  // Makes the phone this person's.
  public func choose(_ choice: PersonChoice) {
    do {
      try household.choose(choice.person)
    } catch {
      failure = error.localizedDescription
    }
  }
}
