import AppSync
import AppSyncServer
import Foundation
import HTTPTypes
import HoneydoServer
import HoneydoSync
import Testing

// Who the server knows, which it learns from its settings.
struct PeopleTests {
  // A phone shows the names before anyone has said who they are, so it can't name a member.
  @Test func namesBothPeopleToAPhoneThatHasNotChosen() async throws {
    try await withServer { client in
      var phone = Phone(client, .owner)
      phone.headers[header(honeydo.headers.member)] = nil
      let answer = try await phone.send(.get, "/v1/people")
      #expect(answer.status == .ok)
      #expect(
        answer.text == """
          {"people":[{"id":"\(Person.owner.id)","name":"Ann"},\
          {"id":"\(Person.second.id)","name":"Ben"}]}
          """
      )

      phone.headers[header(honeydo.headers.appKey)] = "wrong"
      let refused = try await phone.send(.get, "/v1/people")
      #expect(refused.status == .unauthorized)
      #expect(!refused.text.contains("Ann"))
    }
  }

  @Test(arguments: names.keys.sorted(), [nil, ""])
  func needsBothNames(name: String, value: String?) {
    var environment = names
    environment[name] = value
    let settings = ServerSettings(prefix: "HONEYDO", environment: environment)
    let error = #expect(throws: StartupError.self) { try HoneydoServer(settings) }
    #expect(error?.description == "\(name) is required.")
  }

  @Test func syncsOnlyWithTheTwoPeople() async throws {
    try await withServer { client in
      for person in Person.allCases {
        #expect(try await Phone(client, person).pull().status == .ok)
      }
      for (member, status) in [(UUID().uuidString, 403), ("Ann", 400), (nil, 400)] {
        var phone = Phone(client, .owner)
        phone.headers[header(honeydo.headers.member)] = member
        let refused = try await phone.pull()
        #expect(refused.status.code == status, "\(member ?? "no member")")
      }
    }
  }
}
