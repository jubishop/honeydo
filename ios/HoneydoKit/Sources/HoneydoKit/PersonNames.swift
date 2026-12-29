import Foundation
import GRDB
import HoneydoSync

// What the app calls the household's two people, which only the server's settings hold.
public struct PersonNames: Hashable, Sendable {
  let owner: String
  let second: String

  init(owner: String, second: String) {
    self.owner = owner
    self.second = second
  }

  // The names in the server's answer, or nil for one that leaves either out.
  init?(_ response: PeopleResponse) {
    func name(_ person: Person) -> String? {
      response.people.first { $0.id == person.id }?.name
    }
    guard let owner = name(.owner), let second = name(.second) else { return nil }
    self.init(owner: owner, second: second)
  }

  subscript(_ person: Person) -> String {
    switch person {
    case .owner: owner
    case .second: second
    }
  }

  // Both people, by name, for whoever says which of them they are.
  public var choices: [PersonChoice] {
    Person.allCases.map { PersonChoice(person: $0, label: self[$0]) }
  }

  // The server's last answer, or nil before its first.
  static func fetch(_ db: Database) throws -> PersonNames? {
    guard let row = try Row.fetchOne(db, sql: "SELECT owner, second FROM personNames WHERE id = 1")
    else { return nil }
    return PersonNames(owner: row["owner"], second: row["second"])
  }

  func save(_ db: Database) throws {
    try db.execute(
      sql: "INSERT OR REPLACE INTO personNames (id, owner, second) VALUES (1, ?, ?)",
      arguments: [owner, second]
    )
  }
}

// One of the household's two people, with what a control that offers both calls them.
public struct PersonChoice: Identifiable, Hashable, Sendable {
  public let person: Person
  public let label: String

  public var id: Person { person }
}

// Who uses this phone, with what the app calls each person and list for them.
public struct Viewer: Hashable, Sendable {
  let person: Person
  let names: PersonNames

  // What a control calls a list.
  func label(of list: Person) -> String {
    list == person ? "Mine" : "\(names[list])'s"
  }

  // The two lists for a control, their own first.
  var lists: [PersonChoice] {
    [person, person.other].map { PersonChoice(person: $0, label: label(of: $0)) }
  }

  // What a list's own title calls it, by pronoun since a name makes the title too long.
  func title(of list: Person) -> String {
    guard list != person else { return "My List" }
    return switch list {
    case .owner: "His List"
    case .second: "Her List"
    }
  }

  // The two lists by title, their own first.
  var titles: [PersonChoice] {
    [person, person.other].map { PersonChoice(person: $0, label: title(of: $0)) }
  }
}

extension Person {
  // The other one of the household's two people.
  var other: Person {
    switch self {
    case .owner: .second
    case .second: .owner
    }
  }
}
