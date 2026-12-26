import XCTest

final class NotificationTests: XCTestCase {
  // The task Sam assigned Alex, among the sample tasks.
  private let cake = "5A000000-0000-4000-8000-000000000001"

  override func setUp() {
    continueAfterFailure = false
  }

  // Someone taps a notification while the app is closed, before the phone has the task, which opens
  // once it arrives, on its list.
  @MainActor
  func testATappedNotificationOpensItsTask() throws {
    let first = XCUIApplication.honeydo()
    first.choose("Sam")
    first.terminate()
    let app = XCUIApplication.honeydo(fresh: false, server: "sample-tasks", tapped: cake)
    XCTAssertTrue(app.navigationBars["Edit Task"].waitForExistence(timeout: 10))
    XCTAssertEqual(app.textFields["Title"].text, "Pick up the cake")
    app.navigationBars["Edit Task"].buttons["Cancel"].tap()
    XCTAssertTrue(app.listChoice("Alex's").wait(for: \.isSelected, toEqual: true, timeout: 10))
  }
}
