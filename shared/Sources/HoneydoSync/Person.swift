import Foundation

// The household's two people, the only ones who use the app. Their IDs never change, so a person is
// the same one on every phone they use, however often they install the app. Tasks name a person by
// ID, and the server's settings hold their names.
public enum Person: Hashable, Sendable, CaseIterable {
  case owner
  case second

  public var id: UUID {
    switch self {
    case .owner:
      // EEC4E97D-7EC4-4362-ACBA-43C78DB8AAFD
      UUID(
        uuid: (
          0xEE, 0xC4, 0xE9, 0x7D, 0x7E, 0xC4, 0x43, 0x62, 0xAC, 0xBA, 0x43, 0xC7, 0x8D, 0xB8, 0xAA,
          0xFD
        )
      )
    case .second:
      // 0873F8F2-9202-4FCF-BA24-F47D6801F3B3
      UUID(
        uuid: (
          0x08, 0x73, 0xF8, 0xF2, 0x92, 0x02, 0x4F, 0xCF, 0xBA, 0x24, 0xF4, 0x7D, 0x68, 0x01, 0xF3,
          0xB3
        )
      )
    }
  }

  // The person with this ID, or nil for anyone else's.
  public init?(id: UUID) {
    guard let person = Self.allCases.first(where: { $0.id == id }) else { return nil }
    self = person
  }

  // The name of the change feed this person's phones read, which never changes either.
  var feed: String {
    switch self {
    case .owner: "owner"
    case .second: "second"
    }
  }
}
