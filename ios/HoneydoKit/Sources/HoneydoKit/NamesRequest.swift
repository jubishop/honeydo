import AppSync
import AppSyncPhone
import Foundation
import HoneydoSync

// Asks the server for the two people's names.
struct NamesRequest: Sendable {
  enum Failure: Error, Equatable {
    // The phone has no network connection.
    case offline
    // The server can't be reached, failed, refused the request, or sent what the phone couldn't
    // read, which is a problem to report when it says that something is wrong.
    case unreachable(SyncProblem?)
    // The server no longer serves this build.
    case updateRequired
  }

  let server: SyncServer
  let transport: any HTTPTransport

  // The errors of a phone with no network connection, as sync knows them.
  private static let offline: Set<URLError.Code> = [
    .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .callIsActive,
  ]

  func send() async throws(Failure) -> PersonNames {
    let path = SyncAPI.Path.people
    let data: Data
    let response: HTTPURLResponse
    do {
      (data, response) = try await transport.send(server.request("GET", path, member: nil))
    } catch let error as URLError where Self.offline.contains(error.code) {
      throw .offline
    } catch {
      throw .unreachable(nil)
    }
    switch response.statusCode {
    case 200:
      do {
        let answer = try JSONDecoder().decode(PeopleResponse.self, from: data)
        if let names = PersonNames(answer) { return names }
      } catch {
        // Not an answer of the server's, as from a network that wants a sign-in first.
      }
      throw .unreachable(.unreadable(path: path))
    case 426: throw .updateRequired
    case let status where (400..<500).contains(status):
      throw .unreachable(.refused(status: status, code: Self.errorCode(data)))
    default: throw .unreachable(nil)
    }
  }

  // The code in the server's error, or nil for a body that isn't the server's, such as a proxy's
  // error page.
  private static func errorCode(_ data: Data) -> String? {
    do {
      return try JSONDecoder().decode(ErrorResponse.self, from: data).code.rawValue
    } catch {
      return nil
    }
  }
}
