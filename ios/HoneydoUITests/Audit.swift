import XCTest

extension XCUIApplication {
  // Audits the screen for contrast, clipped text, hit regions, and Dynamic
  // Type, one check at a time: in the iOS 27 Simulator, Screenr's audits of
  // several checks at once sometimes never finished while another Simulator
  // ran tests, and audits of one check each always did. Use it in place of
  // `performAccessibilityAudit(for:_:)`.
  //
  // It passes over the Dynamic Type of the texts `pushedOff` names. That check
  // enlarges the screen's text and fails any that it no longer finds, as when
  // what is above pushes it off the screen. It calls such a text's sizes
  // partially unsupported, and a fixed size unsupported, which fails even here.
  //
  // It passes over the contrast of what has scrolled beneath the navigation bar, which blurs it, or
  // partly off the screen.
  //
  // Each issue it reports goes to the test's log with its element, since the
  // failure names only the check.
  @MainActor
  func performHoneydoAudit(pushedOff: Set<String> = []) throws {
    let checks: [XCUIAccessibilityAuditType] = [.hitRegion, .contrast, .textClipped, .dynamicType]
    for check in checks {
      try performAccessibilityAudit(for: check) { issue in
        if issue.auditType == .dynamicType, let label = issue.element?.label,
          pushedOff.contains(label), issue.compactDescription.contains("partially unsupported")
        {
          return true
        }
        if issue.auditType == .contrast, let element = issue.element, !self.showsAll(of: element) {
          return true
        }
        print(
          "Audit issue: \(issue.compactDescription). \(issue.detailedDescription) Element: "
            + (issue.element?.debugDescription ?? "none")
        )
        return false
      }
    }
  }

  @MainActor
  private func showsAll(of element: XCUIElement) -> Bool {
    let bar = navigationBars.firstMatch
    guard frame.contains(element.frame) else { return false }
    return !bar.exists || !bar.frame.intersects(element.frame)
      || bar.descendants(matching: .any)[element.label].exists
  }
}
