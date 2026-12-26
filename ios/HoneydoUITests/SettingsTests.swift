import XCTest

final class SettingsTests: XCTestCase {
  // The last section, which larger type pushes off the screen.
  private let feedbackTexts: Set = [
    "Send Feedback", "Tell us what works, what doesn't, and what you'd like Honeydo to do.",
  ]

  override func setUp() {
    continueAfterFailure = false
  }

  // Whoever picked the wrong name changes it in Settings, and the lists become the other person's.
  @MainActor
  func testChangesWhoUsesThePhone() throws {
    let app = XCUIApplication.honeydo(server: "sample-tasks")
    app.choose("Alex")
    app.waitForTasks(["Pick up the cake"])
    app.openSettings()
    XCTAssertTrue(app.settingsChoice("Alex").isSelected)
    try app.performHoneydoAudit(pushedOff: feedbackTexts)
    app.settingsChoice("Sam").tap()
    XCTAssertTrue(app.settingsChoice("Sam").wait(for: \.isSelected, toEqual: true, timeout: 10))
    app.closeSettings()
    XCTAssertTrue(app.listChoice("Alex's").waitForExistence(timeout: 10))
    app.waitForTasks(["Book the dentist"])
  }

  @MainActor
  func testSaysWhenNotificationsAreOff() throws {
    let app = XCUIApplication.honeydo(notifications: "denied")
    app.choose("Alex")
    app.openSettings()
    XCTAssertTrue(app.staticTexts["Notifications Are Off"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.buttons["Turn On in iPhone Settings"].isHittable)
    try app.performHoneydoAudit(
      pushedOff: feedbackTexts.union([
        "Turn On in iPhone Settings",
        "This phone can't remind you of your tasks, or tell you when one is assigned to you or one "
          + "you assigned is done.",
      ])
    )
    app.closeSettings()
  }

  // Edits that haven't synced hold the phone back, since they are still the first person's.
  @MainActor
  func testAnOfflinePhoneStaysItsPersons() throws {
    let app = XCUIApplication.honeydo()
    app.choose("Alex")
    app.terminate()
    let offline = XCUIApplication.honeydo(fresh: false, server: "offline")
    offline.addTask("Clean the garage")
    offline.openSettings()
    offline.settingsChoice("Sam").tap()
    let alert = offline.alerts.firstMatch
    XCTAssertTrue(alert.waitForExistence(timeout: 10))
    alert.buttons.firstMatch.tap()
    XCTAssertTrue(offline.settingsChoice("Alex").isSelected)
    offline.closeSettings()
    offline.waitForTasks(["Clean the garage"])
  }
}

extension XCUIApplication {
  // One of the two people in Settings.
  @MainActor
  fileprivate func settingsChoice(_ name: String) -> XCUIElement {
    collectionViews.buttons[name]
  }
}
