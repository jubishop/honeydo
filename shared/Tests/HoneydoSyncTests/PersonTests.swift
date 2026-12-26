import Foundation
import HoneydoSync
import Testing

struct PersonTests {
  // Tasks on the server and on phones name people by these IDs, so they can never change.
  @Test func peopleKeepTheirIDs() {
    #expect(Person.allCases == [.owner, .second])
    #expect(Person.owner.id.uuidString == "EEC4E97D-7EC4-4362-ACBA-43C78DB8AAFD")
    #expect(Person.second.id.uuidString == "0873F8F2-9202-4FCF-BA24-F47D6801F3B3")
  }

  @Test func onlyTheirIDsNameAPerson() {
    for person in Person.allCases { #expect(Person(id: person.id) == person) }
    #expect(Person(id: UUID()) == nil)
  }
}
