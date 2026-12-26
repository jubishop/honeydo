import XCTest

final class LaunchTests: XCTestCase {
  @MainActor
  func testOpensToItsList() throws {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launch()
    XCTAssertTrue(app.navigationBars["Honeydo"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["No Tasks"].exists)
    try app.performHoneydoAudit()
  }
}
