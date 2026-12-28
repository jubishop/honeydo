import Foundation
import Testing

@testable import HoneydoKit

// Which text in a note a tap opens, and what it opens.
struct NoteLinkTests {
  @Test(arguments: [
    ("https://example.com/drills?size=5#red", "https://example.com/drills?size=5#red"),
    ("http://example.com", "http://example.com"),
    ("HTTPS://EXAMPLE.COM", "HTTPS://EXAMPLE.COM"),
    ("sam@example.com", "mailto:sam@example.com"),
    ("mailto:sam@example.com", "mailto:sam@example.com"),
  ])
  func opensWebAndEmailAddresses(_ address: String, _ url: String) throws {
    let link = try #require(NoteLink.links(in: address).first)
    #expect(link.text == address)
    #expect(link.url.absoluteString == url)
  }

  // iOS gives it `https`, but macOS `http`.
  @Test(arguments: ["example.com", "www.example.co.uk/drills"])
  func opensAWebAddressWithoutAScheme(_ address: String) throws {
    let link = try #require(NoteLink.links(in: address).first)
    #expect(link.text == address)
    #expect(["http://\(address)", "https://\(address)"].contains(link.url.absoluteString))
  }

  @Test(arguments: [
    "", "Before noon", "555-123-4567", "tel:5551234", "Tuesday at 5:00 PM",
    "1 Main Street, Springfield",
    "ftp://example.com", "honeydo://task", "file:///drills", "https://", "sam@", "3.5", "done.Then",
  ])
  func opensNothingElse(_ text: String) {
    #expect(NoteLink.links(in: text).isEmpty)
  }

  // What surrounds a link stays out of it, Markdown included, and the text can hold characters of
  // several UTF-16 units.
  @Test func findsEachLinkInItsPlace() {
    let note = "🎂 See https://example.com/cakes, or (example.com).\n[Sam](sam@example.com)"
    let links = NoteLink.links(in: note)
    #expect(links.map(\.text) == ["https://example.com/cakes", "example.com", "sam@example.com"])
    for link in links {
      #expect((note as NSString).substring(with: link.range) == link.text)
    }
  }
}
