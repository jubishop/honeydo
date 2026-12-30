import XCTest

// An audit whose check threw, as when it ran out of time. XCTest's own error doesn't say which check
// that was, and bin/check-ios reads the name here to tell whether a slow Mac explains the failure.
struct AuditFailure: Error, CustomStringConvertible {
  let check: String
  let reason: String

  var description: String { "The audit failed in its \(check) check: \(reason)" }
}

extension XCUIAccessibilityAuditType {
  fileprivate var checkName: String {
    switch self {
    case .contrast: "contrast"
    case .dynamicType: "Dynamic Type"
    case .textClipped: "clipped-text"
    case .hitRegion: "hit-region"
    default: "other"
    }
  }
}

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
  // It passes over the Dynamic Type of a form's List label too: large text replaces that picker with
  // rows, whose label is another element, so the check no longer finds the one it began with.
  //
  // And it passes over that of the lists' title, which the navigation bar stops enlarging past the
  // xxLarge text size, as it does its own titles.
  //
  // Nor does iOS resize an alert's text at every size, so it passes over that of an alert that shows.
  //
  // It passes over the contrast of what has scrolled beneath the navigation bar, which blurs it, or
  // partly off the screen.
  //
  // It fails clipped text and Dynamic Type only when three runs of the check in a row each find an
  // issue, though not always the same one, and reports the last run's. Both checks lay the screen out
  // at every text size, giving each a fixed moment, and can read a row that hasn't caught up: on a
  // busy Mac any row, and in the first run after a launch the last row on screen, whose old text in
  // its new, narrower frame looks clipped. That row can be gone by the time the check reports it, so
  // that the issue names no element.
  //
  // Each issue it reports goes to the test's log and result with its element, since the failure names
  // only the check, and the log of tests that run in parallel leaves out what they print.
  @MainActor
  func performHoneydoAudit(pushedOff: Set<String> = []) throws {
    let checks: [XCUIAccessibilityAuditType] = [.hitRegion, .contrast, .textClipped, .dynamicType]
    for check in checks {
      if check == .textClipped || check == .dynamicType,
        try !keepsFailing(check, pushedOff: pushedOff)
      {
        continue
      }
      try run(check) { issue in
        if self.passesOver(issue, pushedOff: pushedOff) { return true }
        self.report(issue)
        return false
      }
    }
  }

  // Audits the form of a task or project, which goes on below the screen. Large text pushes the rows
  // that start lower down off it, and a change to the form can change which of those the Dynamic Type
  // check fails, even where they stay in place. So this goes by where they are, not by their names. The
  // check can name a row's text or its button.
  @MainActor
  func performHoneydoFormAudit() throws {
    let screen = try snapshot()
    var low: Set<String> = []
    func addLow(_ part: any XCUIElementSnapshot) {
      if part.frame.midY > 0.35 * screen.frame.maxY, !part.label.isEmpty { low.insert(part.label) }
      part.children.forEach(addLow)
    }
    addLow(screen)
    try performHoneydoAudit(pushedOff: low)
  }

  // Runs one check, and names it in the error of one that throws.
  @MainActor
  private func run(
    _ check: XCUIAccessibilityAuditType,
    _ handler: @escaping (XCUIAccessibilityAuditIssue) throws -> Bool
  ) throws {
    do {
      try performAccessibilityAudit(for: check, handler)
    } catch {
      throw AuditFailure(check: check.checkName, reason: error.localizedDescription)
    }
  }

  @MainActor
  private func report(_ issue: XCUIAccessibilityAuditIssue) {
    let text =
      "Audit issue: \(issue.compactDescription). \(issue.detailedDescription) Element: "
      + (issue.element?.debugDescription ?? "none")
    print(text)
    XCTContext.runActivity(named: "Audit issue") { activity in
      let attachment = XCTAttachment(string: text)
      attachment.name = "Audit issue"
      attachment.lifetime = .keepAlways
      activity.add(attachment)
    }
  }

  // Whether two runs of a check each find an issue.
  @MainActor
  private func keepsFailing(
    _ check: XCUIAccessibilityAuditType,
    pushedOff: Set<String>
  ) throws -> Bool {
    for _ in 0..<2 {
      var fails = false
      try run(check) { issue in
        if !self.passesOver(issue, pushedOff: pushedOff) { fails = true }
        return true
      }
      if !fails { return false }
    }
    return true
  }

  @MainActor
  private func passesOver(_ issue: XCUIAccessibilityAuditIssue, pushedOff: Set<String>) -> Bool {
    // An issue with an alert's button names no element.
    if issue.auditType == .dynamicType, alerts.firstMatch.exists {
      return issue.compactDescription.contains("partially unsupported")
    }
    guard let element = issue.element else { return false }
    switch issue.auditType {
    case .dynamicType:
      return issue.compactDescription.contains("partially unsupported")
        && (pushedOff.contains(element.label) || element.label == "List" || isListTitle(element))
    case .contrast: return !showsAll(of: element)
    default: return false
    }
  }

  // Whether this is the title of the lists, not something below their bar with the same label.
  @MainActor
  private func isListTitle(_ element: XCUIElement) -> Bool {
    guard ["My List", "Her List", "His List"].contains(element.label) else { return false }
    let bar = navigationBars[element.label]
    return bar.exists && bar.frame.contains(element.frame)
  }

  @MainActor
  private func showsAll(of element: XCUIElement) -> Bool {
    guard frame.contains(element.frame) else { return false }
    // A sheet's bar comes after the one it covers, which ends higher up. What has scrolled past it is
    // above it.
    guard let bar = navigationBars.allElementsBoundByIndex.last else { return true }
    return element.frame.minY >= bar.frame.maxY
      || bar.descendants(matching: .any)[element.label].exists
  }
}
