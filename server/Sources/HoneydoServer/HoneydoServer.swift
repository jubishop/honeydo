import AppSync
import AppSyncServer
import HoneydoSync

// The household's server: each person's feed of the tasks they may see, and the two people's names.
public struct HoneydoServer: ServerApp {
  // The server's own settings, as its usage text describes them.
  public static let help = [
    "HONEYDO_OWNER_NAME", "    Required. The owner's name, as the app shows it.",
    "HONEYDO_SECOND_PERSON_NAME", "    Required. The other person's name, as the app shows it.",
  ]

  public let definition = honeydo
  public let migrations: [Migration] = [.syncTables]
  private let people: PeopleResponse

  // Throws for a missing name.
  public init(_ settings: ServerSettings) throws {
    people = PeopleResponse(people: [
      .init(id: Person.owner.id, name: try settings.required("OWNER_NAME")),
      .init(id: Person.second.id, name: try settings.required("SECOND_PERSON_NAME")),
    ])
  }

  public func routes(on server: Server) -> [ServerRoute] {
    [
      ServerRoute(.get, SyncAPI.Path.people, needsMember: false) { _ in try .json(people) }
    ]
  }
}
