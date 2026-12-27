import XCTest

// What someone may do with the other person's own tasks, which is everything but hide them.
final class OtherListTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  // Alex had completed the drill. Completed says so there and on Sam's own phone.
  @MainActor
  func testCompletesArrangesEditsAndDeletesTheOtherPersonsTasks() throws {
    let app = XCUIApplication.honeydo(server: "sample-tasks")
    app.choose("Alex")
    app.show("Sam's")
    app.waitForTasks(["Book the dentist"])
    XCTAssertFalse(app.buttons["Sort by Due Date"].isEnabled)
    app.buttons["Complete Book the dentist"].tap()
    app.buttons["Completed (2)"].tap()
    app.waitForTasks(["Book the dentist", "Return the drill"])
    XCTAssertEqual(app.task("Book the dentist").text, "Done by you, Has a photo")
    XCTAssertEqual(app.task("Return the drill").text, "Done by you")
    try app.performHoneydoAudit()
    for title in ["Book the dentist", "Return the drill"] {
      app.buttons["Put Back \(title)"].tap()
      XCTAssertTrue(app.buttons["Complete \(title)"].waitForExistence(timeout: 10))
    }
    app.waitForTasks(["Return the drill", "Book the dentist"])
    XCTAssertEqual(app.task("Return the drill").text, "")

    app.drag("Book the dentist", onto: "Return the drill")
    app.waitForTasks(["Book the dentist", "Return the drill"])
    app.edit("Return the drill")
    app.textFields["Title"].replaceText("Return the saw\n")
    app.flip("Due Date")
    app.reveal(app.buttons["Delete Task"])
    XCTAssertFalse(app.switches["Private"].exists)
    app.finishForm("Save")
    app.waitForTasks(["Book the dentist", "Return the saw"])
    app.buttons["Sort by Due Date"].tap()
    app.waitForTasks(["Return the saw", "Book the dentist"])

    app.task("Return the saw").swipeLeft()
    app.buttons["Delete"].tap()
    app.waitForTasks(["Book the dentist"])
    app.edit("Book the dentist")
    app.deleteFromForm()
    app.buttons["Upcoming (1)"].tap()
    app.waitForTasks(["Plan the garden"])
  }

  // Moved to one's own list, it is one's own, which can be hidden.
  @MainActor
  func testMovesTheOtherPersonsTaskToOnesOwnListAndHidesIt() throws {
    let app = XCUIApplication.honeydo(server: "sample-tasks")
    app.choose("Alex")
    app.show("Sam's")
    app.edit("Book the dentist")
    XCTAssertFalse(app.switches["Private"].exists)
    app.putOnList("Mine")
    app.finishForm("Save")
    XCTAssertTrue(app.task("Book the dentist").waitForNonExistence(timeout: 10))
    app.show("Mine")
    app.waitForTasks(["Book the dentist", "Pick up the cake"])
    XCTAssertEqual(app.task("Book the dentist").text, "Has a photo")
    app.edit("Book the dentist")
    app.flip("Private")
    app.finishForm("Save")
    XCTAssertTrue(
      app.task("Book the dentist")
        .wait(for: \.text, toEqual: "Private, Has a photo", timeout: 10)
    )
  }

  // Alex completed it, and nobody else's own completions say who did them.
  @MainActor
  func testCompletedNamesWhoeverElseDidATask() throws {
    let app = XCUIApplication.honeydo(server: "sample-tasks")
    app.choose("Sam")
    app.buttons["Complete Book the dentist"].tap()
    app.buttons["Completed (2)"].tap()
    app.waitForTasks(["Book the dentist", "Return the drill"])
    XCTAssertEqual(app.task("Book the dentist").text, "Has a photo")
    XCTAssertEqual(app.task("Return the drill").text, "Done by Alex")
  }
}
