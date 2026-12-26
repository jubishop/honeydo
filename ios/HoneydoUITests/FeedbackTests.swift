import XCTest

final class FeedbackTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  func testSendsFeedbackFromSettings() throws {
    let app = XCUIApplication.honeydo()
    app.choose("Alex")
    app.openSettings()
    app.buttons["Send Feedback"].tap()
    let bar = app.navigationBars["Send Feedback"]
    XCTAssertTrue(bar.waitForExistence(timeout: 10))
    XCTAssertFalse(bar.buttons["Send"].isEnabled)
    XCTAssertTrue(app.buttons["Attach Screenshots"].exists)
    try app.performHoneydoAudit()

    let message = app.textFields["Your Feedback"]
    message.tap()
    message.typeText("The sort button is hard to find")
    // Still found by its name, which VoiceOver reads.
    XCTAssertEqual(message.label, "Your Feedback")
    bar.buttons["Send"].tap()
    XCTAssertTrue(app.staticTexts["Thanks for Your Feedback"].waitForExistence(timeout: 10))
    try app.performHoneydoAudit()
    bar.buttons["Done"].tap()
    XCTAssertTrue(bar.waitForNonExistence(timeout: 10))
    app.closeSettings()
  }
}
