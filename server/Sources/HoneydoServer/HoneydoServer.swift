import AppSync
import AppSyncServer
import Foundation
import HoneydoSync

// The household's server: each person's feed of the tasks they may see, the two people's names, and
// the notifications of their tasks.
public struct HoneydoServer: ServerApp {
  // The server's own settings, as its usage text describes them.
  public static let help = [
    "HONEYDO_OWNER_NAME", "    Required. The owner's name, as the app shows it.",
    "HONEYDO_SECOND_PERSON_NAME", "    Required. The other person's name, as the app shows it.",
    "APPLE_TEAM_ID", "    The Apple developer team that the push key belongs to.",
    "APNS_KEY_ID", "    The push key's ID.",
    "APNS_PRIVATE_KEY",
    "    The push key: its .p8 file's text, or on one line, only the base64 in it. Without these",
    "    three, the server sends no notifications.",
  ]

  public let definition = honeydo
  public let migrations: [Migration] = [
    .syncTables, .notificationTables, .turnTable, .unusedTemplateTable, .personZoneTable,
  ]
  private let people: PeopleResponse
  private let credentials: Result<APNsCredentials?, any Error>
  private let hosts: APNsHosts

  // Throws for a missing name. Tests name a stand-in for Apple's push service.
  public init(_ settings: ServerSettings, pushesTo hosts: APNsHosts = .apple) throws {
    credentials = Result { try APNsCredentials(settings) }
    self.hosts = hosts
    people = PeopleResponse(people: [
      .init(id: Person.owner.id, name: try settings.required("OWNER_NAME")),
      .init(id: Person.second.id, name: try settings.required("SECOND_PERSON_NAME")),
    ])
  }

  public func routes(on server: Server) -> [ServerRoute] {
    [
      ServerRoute(.get, SyncAPI.Path.people, needsMember: false) { _ in try .json(people) }
    ] + deviceRoutes(on: server)
  }

  public func recordChanged(_ change: RecordChange, in transaction: Transaction) async throws {
    guard change.after.type == .task else { return }
    try await transaction.schedule(change)
    try await transaction.countDue(change.after, at: change.arrival.time)
    // Clocks name the phones that made the edits.
    let changed = change.after.fields.filter { change.before?.fields[$0.key] != $0.value }
    try await transaction.recordBadges(
      on: Set(changed.values.map(\.clock.phone)),
      at: change.arrival.time
    )
  }

  // A phone can erase only what someone deleted, with what went with it.
  public func recordsToErase(
    _ request: ErasureRequest,
    in transaction: Transaction
  ) async throws -> [SyncRecord] {
    try await transaction.erasable(request)
  }

  public func recordErased(_ erasure: RecordErasure, in transaction: Transaction) async throws {
    guard erasure.record.type == .task else { return }
    try await transaction.forget(erasure.record)
  }

  public func feedsRotated(at time: Int, in transaction: Transaction) async throws {
    try await transaction.restored(at: time)
  }

  public func services(on server: Server) -> [ServerService] {
    [
      ServerService {
        let apns = apnsClient(on: server)
        let sender = Sender(
          server: server,
          names: Dictionary(uniqueKeysWithValues: people.people.map { ($0.id, $0.name) }),
          apns: apns
        )
        do {
          try await sender.run()
        } catch {
          await apns?.close()
          throw error
        }
      },
      .daily("erasing", on: server) {
        try await server.write { transaction in
          let now = server.clock.milliseconds
          try await transaction.eraseExpired(at: now)
          try await transaction.eraseUnusedTemplates(at: now)
        }
      },
    ]
  }

  // The client of Apple's push service, or nil without the settings it needs. Notifications then
  // stay off, but the lists still sync.
  private func apnsClient(on server: Server) -> APNs? {
    do {
      guard let credentials = try credentials.get() else {
        FileHandle.standardOutput.write(
          Data("{\"event\":\"push delivery off\",\"reason\":\"no APNs settings\"}\n".utf8)
        )
        return nil
      }
      return APNs(credentials, hosts: hosts, clock: server.clock)
    } catch {
      var fields: [String: String] = [:]
      switch error {
      case APNsCredentials.Failure.missing(let names):
        fields["missing"] = names.joined(separator: ",")
      default: fields["reason"] = "invalid key"
      }
      server.reporter.report("push delivery off", fields: fields)
      return nil
    }
  }
}
