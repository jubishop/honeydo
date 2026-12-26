import HoneydoSync

// What the app calls the household's two people.
public struct PersonNames: Equatable, Sendable {
  public let owner: String
  public let second: String

  public init(owner: String, second: String) {
    self.owner = owner
    self.second = second
  }

  // Stand-ins until the app asks its server, the only place that holds the household's own names.
  public static let madeUp = PersonNames(owner: "Alex", second: "Sam")

  public subscript(_ person: Person) -> String {
    switch person {
    case .owner: owner
    case .second: second
    }
  }
}

extension Person {
  // The other one of the household's two people.
  public var other: Person {
    switch self {
    case .owner: .second
    case .second: .owner
    }
  }
}
