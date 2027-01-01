import XCTest

// The screenshots of the app that the README and the website show, of the made-up household in the
// "showcase" server, on Alex's phone on a Saturday morning. bin/screenshots runs these under a test plan of
// their own and keeps each one under its name.
final class ScreenshotTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  func testOwnList() {
    let app = launch()
    capture("my-list")

    app.buttons["Checklist of Clean the kitchen"].tap()
    XCTAssertTrue(app.buttons["Scrub the sink"].waitForExistence(timeout: 10))
    capture("checklist")
    app.buttons["Checklist of Clean the kitchen"].tap()

    app.openProject("Weekend at the cabin")
    app.buttons["Checklist of Pack the cooler"].tap()
    XCTAssertTrue(app.buttons["Breakfast"].waitForExistence(timeout: 10))
    capture("project")
    app.closeProject("Weekend at the cabin")

    // All four groups show, which leaves room for only two of them unfolded.
    for group in ["Upcoming (2)", "Someday (3)"] {
      app.reveal(app.buttons[group])
      app.buttons[group].tap()
    }
    app.scroll(app.buttons["Upcoming (2)"], to: 180)
    XCTAssertTrue(app.buttons["Recently Deleted (1)"].isHittable)
    capture("groups")
  }

  @MainActor
  func testOtherList() {
    let app = launch()
    app.show("Sam's")
    XCTAssertTrue(app.task("Pick up the dry cleaning").waitForExistence(timeout: 10))
    capture("other-list")
  }

  // Assigning a task, with the switches that say when it notifies.
  @MainActor
  func testNotifications() {
    let app = launch()
    app.edit("Book the car service")
    app.putOnList("Sam's")
    app.flip("Right now")
    app.flip("When it's done")
    app.scroll(app.switches["When it's done"], to: 740)
    capture("notifications")
  }

  @MainActor
  func testTask() {
    let app = launch()
    app.edit("Buy paint for the hall")
    XCTAssertTrue(app.buttons["Photo"].waitForExistence(timeout: 10))
    capture("task")
  }

  @MainActor
  func testRepeating() {
    let app = launch()
    app.edit("Clean the kitchen")
    let missed = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'If one is missed'"))
      .firstMatch
    app.scroll(missed, to: 640)
    capture("repeating")
  }

  @MainActor
  func testHistory() {
    let app = launch()
    app.edit("Clean the kitchen")
    app.buttons["History, Done 4 times"].tap()
    XCTAssertTrue(app.navigationBars["Done 4 times"].waitForExistence(timeout: 10))
    app.historyEntry("Sep 26, 2026").tap()
    app.historyEntry("Sep 19, 2026").tap()
    capture("history")
  }

  @MainActor
  func testSettings() {
    let app = launch()
    app.openSettings()
    capture("settings")
  }

  // Opens Alex's list on Saturday, October 10, 2026, at the time that the status bar shows.
  @MainActor
  private func launch() -> XCUIApplication {
    let app = XCUIApplication.honeydo(
      now: DateComponents(
        calendar: .current,
        year: 2026,
        month: 10,
        day: 10,
        hour: 9,
        minute: 41
      )
      .date,
      server: "showcase"
    )
    app.choose("Alex")
    let photo = NSPredicate(format: "value CONTAINS 'Has a photo'")
    let paint = app.buttons.matching(identifier: "task").matching(photo).firstMatch
    XCTAssertTrue(paint.waitForExistence(timeout: 10))
    return app
  }

  // Keeps what is on screen, status bar included, under this name in the result bundle, once two
  // pictures half a second apart are the same, so that nothing is still moving or fading.
  @MainActor
  private func capture(_ name: String) {
    var screenshot = XCUIScreen.main.screenshot()
    var isStill = false
    for _ in 0..<20 where !isStill {
      Thread.sleep(forTimeInterval: 0.5)
      let next = XCUIScreen.main.screenshot()
      isStill = next.pngRepresentation == screenshot.pngRepresentation
      screenshot = next
    }
    XCTAssertTrue(isStill, "The screen never stopped changing.")
    let attachment = XCTAttachment(screenshot: screenshot)
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}
