import XCTest

final class SomedayTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  // A swipe puts a task into a collapsed group below the list, where a drag moves it, and another takes it out
  // on top.
  @MainActor
  func testSwipesMoveATaskIntoSomedayAndOut() throws {
    let app = XCUIApplication.honeydo()
    app.choose("Alex")
    for title in ["Wash the car", "Build a treehouse", "Sort the old photos"] { app.addTask(title) }
    app.swipeRight("Build a treehouse", toTap: "Move to Someday")
    XCTAssertTrue(app.buttons["Someday (1)"].waitForExistence(timeout: 10))
    app.waitForTasks(["Sort the old photos", "Wash the car"])
    app.swipeRight("Sort the old photos", toTap: "Move to Someday")
    let someday = app.buttons["Someday (2)"]
    XCTAssertTrue(someday.waitForExistence(timeout: 10))
    XCTAssertGreaterThan(someday.frame.minY, app.task("Wash the car").frame.maxY)
    someday.tap()
    app.waitForTasks(["Wash the car", "Sort the old photos", "Build a treehouse"])
    try app.performHoneydoAudit()

    app.drag("Build a treehouse", onto: "Sort the old photos")
    app.waitForTasks(["Wash the car", "Build a treehouse", "Sort the old photos"])
    app.swipeRight("Sort the old photos", toTap: "Move to List")
    app.waitForTasks(["Sort the old photos", "Wash the car", "Build a treehouse"])
    XCTAssertTrue(app.buttons["Someday (1)"].exists)
  }

  // The form says what Someday has none of, in place of the dates, and brings those back with another choice.
  @MainActor
  func testTheFormPutsATaskIntoSomeday() throws {
    let app = XCUIApplication.honeydo()
    app.choose("Alex")
    // Return ends typing, whose keyboard would cover the note below Starts.
    app.startTask("Build a treehouse\n")
    app.flip("Due Date")
    app.pickStart("Someday")
    XCTAssertTrue(app.switches["Due Date"].waitForNonExistence(timeout: 10))
    let note = "Waits under Someday, with no dates, repeat, or timed reminders."
    XCTAssertTrue(app.staticTexts[note].waitForExistence(timeout: 10))
    for name in ["Never", "Until it's done"] {
      XCTAssertFalse(app.descendants(matching: .any)[name].exists, name)
    }
    try app.performHoneydoFormAudit()
    app.pickStart("Now")
    XCTAssertEqual(app.formSwitch("Due Date").text, "1")
    app.pickStart("Someday")
    app.finishForm("Add")
    app.buttons["Someday (1)"].tap()
    app.waitForTasks(["Build a treehouse"])
    XCTAssertEqual(app.task("Build a treehouse").text, "")

    app.edit("Build a treehouse")
    app.pickStart("On a Date")
    app.finishForm("Save")
    app.buttons["Upcoming (1)"].tap()
    app.waitForTasks(["Build a treehouse"])
    XCTAssertEqual(app.task("Build a treehouse").text, "Starts Tomorrow")
    XCTAssertFalse(app.buttons["Someday (1)"].exists)
  }
}
