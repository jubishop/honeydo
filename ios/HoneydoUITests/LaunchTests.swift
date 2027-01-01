import XCTest

final class LaunchTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  // A new phone asks which of the two people uses it, once. After the choice, the app opens to that
  // person's own list, and its title's menu switches to the other's.
  @MainActor
  func testAsksWhoUsesThePhoneAtFirstLaunchOnlyThenOpensTheirList() throws {
    let app = XCUIApplication.honeydo(server: "sample-tasks")
    XCTAssertTrue(app.navigationBars["Welcome to Honeydo"].waitForExistence(timeout: 10))
    XCTAssertEqual(
      app.collectionViews.buttons.allElementsBoundByIndex.map(\.label),
      ["Alex", "Sam"]
    )
    try app.performHoneydoAudit()
    app.choose("Sam")
    app.waitForTasks(["Book the dentist"])
    app.show("Alex's")
    app.waitForTasks(["Pick up the cake"])
    XCTAssertTrue(app.task("Pick up the cake").text.contains("From you"))

    app.terminate()
    let again = XCUIApplication.honeydo(fresh: false, server: "sample-tasks")
    XCTAssertTrue(again.listChoice("Mine").waitForExistence(timeout: 10))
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

  // Each list's title is in the exact middle of the bar, between its only two buttons. A second button on
  // one side pushes it off center only once larger text widens both.
  @MainActor
  func testTheTitleOfEachListIsCentered() throws {
    let app = XCUIApplication.honeydo(textSize: .extraExtraLarge)
    app.choose("Alex")
    for list in ["Mine", "Sam's"] {
      if list != "Mine" { app.show(list) }
      let title = app.listChoice(list)
      XCTAssertEqual(title.frame.midX, app.frame.midX, accuracy: 0.5, list)
      // The title's menu holds another button, which has no label.
      let buttons = app.navigationBars.buttons.allElementsBoundByIndex.map(\.label)
        .filter { !$0.isEmpty }
      XCTAssertEqual(Set(buttons), ["Settings", title.label, "New Task"], list)
    }
  }

  // Only the server knows the two people's names, so a new phone can't start without it.
  @MainActor
  func testAnOfflineFirstLaunchSaysItNeedsAConnection() throws {
    let app = XCUIApplication.honeydo(server: "offline")
    XCTAssertTrue(app.staticTexts["You're Offline"].waitForExistence(timeout: 10))
    try app.performHoneydoAudit()
  }

  // iOS can launch the app in the background before the phone's first unlock after a restart, when it
  // can't open its database. It does once someone opens the app.
  @MainActor
  func testALaunchBeforeTheFirstUnlockStillOpensTheLists() throws {
    let app = XCUIApplication.honeydo(server: "sample-tasks", locked: true)
    app.choose("Sam")
    app.waitForTasks(["Book the dentist"])
  }
}
