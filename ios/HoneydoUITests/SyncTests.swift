import XCTest

final class SyncTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  // A phone that syncs shows nothing about sync. Offline, the lists work as ever, and a bar says how
  // many edits wait to sync.
  @MainActor
  func testOnlyAnOfflinePhoneShowsANoticeWithItsWaitingEdits() throws {
    let app = XCUIApplication.honeydo()
    app.choose("Alex")
    app.addTask("Call the plumber")
    XCTAssertFalse(app.syncNotice().waitForExistence(timeout: 3))

    app.terminate()
    let offline = XCUIApplication.honeydo(fresh: false, server: "offline")
    XCTAssertTrue(offline.syncNotice("Offline").waitForExistence(timeout: 10))
    offline.addTask("Clean the garage")
    XCTAssertTrue(offline.syncNotice("1 edit waiting to sync").waitForExistence(timeout: 10))
    offline.waitForTasks(["Clean the garage", "Call the plumber"])
    try offline.performHoneydoAudit()
  }

  // The bar covers the end of neither a list nor a project's, however long. The largest text makes both
  // longer than the screen.
  @MainActor
  func testAListEndsAboveTheOfflineBar() {
    let app = XCUIApplication.honeydo(server: "showcase")
    app.choose("Alex")
    XCTAssertTrue(app.task("Weekend at the cabin").waitForExistence(timeout: 10))

    app.terminate()
    let offline = XCUIApplication.honeydo(
      fresh: false,
      server: "offline",
      textSize: .accessibilityExtraExtraExtraLarge
    )
    let notice = offline.syncNotice("Offline")
    XCTAssertTrue(notice.waitForExistence(timeout: 10))
    offline.reveal(offline.task("Weekend at the cabin"))
    offline.openProject("Weekend at the cabin")
    let last = offline.task("Download the trail map")
    XCTAssertFalse(last.isHittable)
    offline.scrollToEnd(last)
    XCTAssertLessThanOrEqual(last.frame.maxY, notice.frame.minY)

    offline.closeProject("Weekend at the cabin")
    let deleted = offline.buttons["Recently Deleted (1)"]
    XCTAssertFalse(deleted.exists)
    offline.scrollToEnd(deleted)
    XCTAssertLessThanOrEqual(deleted.frame.maxY, notice.frame.minY)
  }

  // Once the server no longer serves the build, the app asks for the update in place of the lists.
  @MainActor
  func testARequiredUpdateReplacesTheLists() throws {
    let app = XCUIApplication.honeydo(server: "update-required")
    XCTAssertTrue(app.buttons["Open TestFlight"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["Update Honeydo"].exists)
    XCTAssertFalse(app.buttons["New Task"].exists)
    try app.performHoneydoAudit()
  }
}
