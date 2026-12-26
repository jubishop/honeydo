import XCTest

extension XCUIApplication {
  // Audits the screen for contrast, clipped text, hit regions, and Dynamic
  // Type, one check at a time: in the iOS 27 Simulator, Screenr's audits of
  // several checks at once sometimes never finished while another Simulator
  // ran tests, and audits of one check each always did. Use it in place of
  // `performAccessibilityAudit(for:_:)`.
  //
  // Each issue it reports goes to the test's log with its element, since the
  // failure names only the check.
  @MainActor
  func performHoneydoAudit() throws {
    let checks: [XCUIAccessibilityAuditType] = [.hitRegion, .contrast, .textClipped, .dynamicType]
    for check in checks {
      try performAccessibilityAudit(for: check) { issue in
        print(
          "Audit issue: \(issue.compactDescription). \(issue.detailedDescription) Element: "
            + (issue.element?.debugDescription ?? "none")
        )
        return false
      }
    }
  }
}
