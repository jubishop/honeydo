import XCTest

final class LaunchTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  // A new phone asks which of the two people uses it, once. After the choice, the app opens to that
  // person's own list, and a control at the top switches to the other's.
  @MainActor
  func testAsksWhoUsesThePhoneAtFirstLaunchOnlyThenOpensTheirList() throws {
    let app = XCUIApplication.honeydo(sampleTasks: true)
    XCTAssertTrue(app.navigationBars["Welcome to Honeydo"].waitForExistence(timeout: 10))
    XCTAssertEqual(
      app.collectionViews.buttons.allElementsBoundByIndex.map(\.label),
      ["Alex", "Sam"]
    )
    try app.performHoneydoAudit()
    app.choose("Sam")
    XCTAssertTrue(app.listChoice("Mine").isSelected)
    app.waitForTasks(["Book the dentist"])
    app.show("Alex's")
    app.waitForTasks(["Pick up the cake"])
    XCTAssertTrue(app.task("Pick up the cake").text.hasSuffix("From you"))

    app.terminate()
    let again = XCUIApplication.honeydo(fresh: false)
    XCTAssertTrue(again.listChoice("Mine").waitForExistence(timeout: 10))
    XCTAssertTrue(again.listChoice("Mine").isSelected)
    again.waitForTasks(["Book the dentist"])
  }

  @MainActor
  func testAnEmptyListSaysSo() throws {
    let app = XCUIApplication.honeydo()
    app.choose("Alex")
    XCTAssertTrue(app.staticTexts["No Tasks"].waitForExistence(timeout: 10))
    try app.performHoneydoAudit()
    app.show("Sam's")
    XCTAssertTrue(app.staticTexts["No Tasks"].exists)
  }
}
