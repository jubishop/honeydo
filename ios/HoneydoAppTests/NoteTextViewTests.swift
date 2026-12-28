import HoneydoKit
import Testing
import UIKit

@testable import Honeydo

// The note's text view, for what UI tests can't reach: XCTest can't choose one of VoiceOver's actions.
@MainActor
struct NoteTextViewTests {
  @Test func opensALinkFromItsAction() throws {
    let view = NoteTextView()
    var opened: [String] = []
    view.open = { opened.append($0.text) }
    view.show("See example.com, or write to sam@example.com")
    let actions = try #require(view.accessibilityCustomActions)
    #expect(actions.map(\.name) == ["Open example.com", "Open sam@example.com"])
    for action in actions { #expect(action.actionHandler?(action) == true) }
    #expect(opened == ["example.com", "sam@example.com"])
  }
}
