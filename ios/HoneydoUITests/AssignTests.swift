import XCTest

final class AssignTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  // The form starts on the list that shows.
  @MainActor
  func testAssignsEditsAndDeletesATask() throws {
    let app = XCUIApplication.honeydo(server: "sample-tasks")
    app.choose("Alex")
    app.show("Sam's")
    app.startTask("Buy milk")
    XCTAssertFalse(app.switches["Private"].exists)
    app.finishForm("Assign")
    app.waitForTasks(["Buy milk", "Book the dentist"])
    XCTAssertEqual(app.task("Buy milk").text, "From you")
    try app.performHoneydoAudit()

    app.edit("Buy milk")
    app.textFields["Title"].replaceText("Buy oat milk")
    app.finishForm("Save")
    app.waitForTasks(["Buy oat milk", "Book the dentist"])
    app.delete("Buy oat milk")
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
    // Only here can the audit read the last switches, since a new task's form ends with them. This
    // leaves Delete Task just below the screen. While any of its row shows, the audit's smallest text
    // moves it off the screen, and the audit can call it clipped.
    app.scroll(app.switches["When it's done"], to: 825)
    try app.performHoneydoAudit(pushedOff: [
      "Notify Sam", "When it starts", "Add a start time to use this.", "When it's due",
      "Add a due time to use this.", "At another time", "Right now", "Notify Me",
      "When it's done",
    ])
    app.finishForm("Assign")
    XCTAssertTrue(app.staticTexts["No Tasks"].waitForExistence(timeout: 10))
    app.show("Sam's")
    app.waitForTasks(["Buy milk"])
    XCTAssertEqual(app.task("Buy milk").text, "From you")
    app.edit("Buy milk")
    app.delete("Buy milk", inForm: true)
    XCTAssertTrue(app.buttons["Recently Deleted (1)"].waitForExistence(timeout: 10))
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
}
