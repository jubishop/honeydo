import XCTest

final class AssignTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  // The form starts on the list that shows. Whoever assigned a task can edit or withdraw it, but not
  // complete it.
  @MainActor
  func testAssignsEditsAndWithdrawsATask() throws {
    let app = XCUIApplication.honeydo(server: "sample-tasks")
    app.choose("Alex")
    app.show("Sam's")
    app.startTask("Buy milk")
    XCTAssertFalse(app.switches["Private"].exists)
    app.finishForm("Assign")
    app.waitForTasks(["Buy milk", "Book the dentist"])
    XCTAssertEqual(app.task("Buy milk").text, "From you")
    XCTAssertFalse(app.buttons["Complete Buy milk"].exists)
    try app.performHoneydoAudit()

    app.edit("Buy milk")
    app.textFields["Title"].replaceText("Buy oat milk")
    app.finishForm("Save")
    app.waitForTasks(["Buy oat milk", "Book the dentist"])
    app.task("Buy oat milk").swipeLeft()
    app.buttons["Withdraw"].tap()
    app.waitForTasks(["Book the dentist"])
  }

  // Changing the list of one's own task assigns it.
  @MainActor
  func testAssignsATaskAlreadyOnOnesList() throws {
    let app = XCUIApplication.honeydo()
    app.choose("Alex")
    app.addTask("Buy milk")
    app.edit("Buy milk")
    app.putOnList("Sam's")
    app.finishForm("Assign")
    XCTAssertTrue(app.staticTexts["No Tasks"].waitForExistence(timeout: 10))
    app.show("Sam's")
    app.waitForTasks(["Buy milk"])
    XCTAssertEqual(app.task("Buy milk").text, "From you")
    app.edit("Buy milk")
    app.reveal(app.buttons["Withdraw Task"])
    app.buttons["Withdraw Task"].tap()
    let confirm = app.buttons.matching(identifier: "Withdraw Task").element(boundBy: 1)
    XCTAssertTrue(confirm.waitForExistence(timeout: 10))
    confirm.tap()
    XCTAssertTrue(app.staticTexts["No Tasks"].waitForExistence(timeout: 10))
  }

  // A task that someone assigned to the person can't be private, and changing its list sends it back.
  @MainActor
  func testAssignsATaskBack() throws {
    let app = XCUIApplication.honeydo(server: "sample-tasks")
    app.choose("Alex")
    app.waitForTasks(["Pick up the cake"])
    XCTAssertTrue(app.task("Pick up the cake").text.contains("From Sam"))
    app.edit("Pick up the cake")
    XCTAssertTrue(app.staticTexts["From, Sam"].exists)
    XCTAssertFalse(app.switches["Private"].exists)
    app.putOnList("Sam's")
    app.finishForm("Assign")
    XCTAssertTrue(app.staticTexts["No Tasks"].waitForExistence(timeout: 10))
    app.show("Sam's")
    app.waitForTasks(["Pick up the cake", "Book the dentist"])
    XCTAssertTrue(app.task("Pick up the cake").text.contains("From you"))
  }

  // The other person's own tasks open only to read.
  @MainActor
  func testReadsTheOtherPersonsOwnTasks() throws {
    let app = XCUIApplication.honeydo(server: "sample-tasks")
    app.choose("Alex")
    app.show("Sam's")
    app.waitForTasks(["Book the dentist"])
    XCTAssertFalse(app.buttons["Sort by Due Date"].exists)
    XCTAssertFalse(app.buttons["Complete Book the dentist"].exists)
    app.task("Book the dentist").swipeLeft()
    XCTAssertFalse(app.buttons["Delete"].exists)
    XCTAssertFalse(app.buttons["Withdraw"].exists)
    app.task("Book the dentist").tap()
    XCTAssertTrue(app.navigationBars["Sam's Task"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["Any morning works"].exists)
    XCTAssertEqual(app.textFields.count, 0)
    try app.performHoneydoAudit()
    app.buttons["Close"].tap()

    app.buttons["Completed (1)"].tap()
    XCTAssertTrue(app.task("Return the drill").waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["Put Back Return the drill"].exists)

    app.buttons["Upcoming (1)"].tap()
    app.waitForTasks(["Book the dentist", "Plan the garden", "Return the drill"])
    XCTAssertTrue(app.task("Plan the garden").text.hasPrefix("Starts "))
    app.task("Plan the garden").tap()
    XCTAssertTrue(app.staticTexts["Starts"].waitForExistence(timeout: 10))
    try app.performHoneydoAudit()
  }
}
