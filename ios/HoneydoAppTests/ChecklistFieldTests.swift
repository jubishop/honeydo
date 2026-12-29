import AppSyncPhone
import HoneydoSync
import SwiftUI
import Testing
import UIKit

@testable import Honeydo
@testable import HoneydoKit

// The form's fields on screen, when text comes to one besides the one being typed in.
@MainActor
struct ChecklistFieldTests {
  // As a drop does, which leaves the keyboard where it was. Every row hears of it.
  @Test(.timeLimit(.minutes(5)))
  func linesDroppedOnAnotherFieldLeaveTheItemBeingTypedInAlone() async throws {
    let directory = URL.temporaryDirectory.appending(path: "HoneydoAppTests-\(UUID().uuidString)")
    defer {
      do {
        try FileManager.default.removeItem(at: directory)
      } catch {
        Issue.record(error, "Could not remove \(directory)")
      }
    }
    let form = try newForm(in: directory)
    for text in ["Passports", "Towels"] {
      form.setText(inRow: try #require(form.addItem()), to: text)
    }
    let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
    let window = UIWindow(windowScene: scene)
    let screen = Screen(rootView: Form { ChecklistSection(model: form) { _ in } })
    window.rootViewController = screen
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    for await _ in screen.appearance {}

    let note = UITextView()
    window.addSubview(note)
    let passports = try #require(window.field(holding: "Passports"))
    let towels = try #require(window.field(holding: "Towels"))
    #expect(towels.becomeFirstResponder())
    towels.insertText(", big\nHats")
    #expect(form.checklist.map(\.text) == ["Passports", "Towels, big", "Hats"])

    passports.insertText(", both\nChargers")
    let texts = ["Passports, both", "Chargers", "Towels, big", "Hats"]
    #expect(form.checklist.map(\.text) == texts)
    note.insertText("One\nTwo")
    #expect(note.text == "One\nTwo")
    #expect(form.checklist.map(\.text) == texts)
  }

  private func newForm(in directory: URL) throws -> TaskFormModel {
    let household = try Household(
      database: AppDatabase(directory: directory),
      device: nil,
      time: .system
    )
    try household.choose(.owner)
    let names = PersonNames(owner: "Alex", second: "Sam")
    let list = ListModel(household: household, viewer: Viewer(person: .owner, names: names))
    list.add()
    return try #require(list.form)
  }
}

// Tells when its view has appeared, since hiding its window before then leaves UIKit's calls unbalanced.
private final class Screen<Content: View>: UIHostingController<Content> {
  let appearance: AsyncStream<Void>
  private let appeared: AsyncStream<Void>.Continuation

  override init(rootView: Content) {
    (appearance, appeared) = AsyncStream.makeStream()
    super.init(rootView: rootView)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    appeared.finish()
  }
}

extension UIView {
  fileprivate func field(holding text: String) -> UITextView? {
    if let field = self as? UITextView, field.text == text { return field }
    for view in subviews {
      if let field = view.field(holding: text) { return field }
    }
    return nil
  }
}
