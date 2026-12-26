import AppSync
import Foundation

extension SyncAPI.Path {
  public static let people = "/v1/people"
}

// GET /v1/people: the two people, the owner first, with the names that only the server's settings
// hold. A phone asks before it knows which of them uses it, so the request names no member.
public struct PeopleResponse: Hashable, Sendable, Codable {
  public struct NamedPerson: Hashable, Sendable, Codable {
    public var id: UUID
    public var name: String

    public init(id: UUID, name: String) {
      self.id = id
      self.name = name
    }
  }

  public var people: [NamedPerson]

  public init(people: [NamedPerson]) {
    self.people = people
  }
}
