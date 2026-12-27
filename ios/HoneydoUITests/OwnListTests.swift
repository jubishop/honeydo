import XCTest

// What someone may do with the tasks on their own list.
final class OwnListTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  // A new task goes on top.
  @MainActor
  func testAddsEditsAndDeletesATask() throws {
    let app = XCUIApplication.honeydo()
    app.choose("Alex")
    app.addTask("Wash the car")
    // Return ends the title.
    app.startTask("Clean the gutters\n")
    app.finishForm("Add")
    app.waitForTasks(["Clean the gutters", "Wash the car"])
    try app.performHoneydoAudit()

    app.edit("Clean the gutters")
    try app.performHoneydoAudit(pushedOff: [
      "Repeat", "Notify", "When it starts", "Add a start time to use this.", "When it's due",
      "Add a due time to use this.", "At another time", "Private", "Sam can't see a private task.",
      "Delete Task",
    ])
    app.textFields["Title"].replaceText("Clean the back gutters")
    app.textFields["Note"].tap()
    app.textFields["Note"].typeText("The ladder is in the shed")
    app.finishForm("Save")
    app.waitForTasks(["Clean the back gutters", "Wash the car"])
    app.edit("Clean the back gutters")
    XCTAssertEqual(app.textFields["Note"].text, "The ladder is in the shed")

    app.reveal(app.buttons["Delete Task"])
    app.buttons["Delete Task"].tap()
    let confirm = app.buttons.matching(identifier: "Delete Task").element(boundBy: 1)
    XCTAssertTrue(confirm.waitForExistence(timeout: 10))
    confirm.tap()
    app.waitForTasks(["Wash the car"])

    app.task("Wash the car").swipeLeft()
    app.buttons["Delete"].tap()
    XCTAssertTrue(app.staticTexts["No Tasks"].waitForExistence(timeout: 10))
  }

  // Completing a task moves it to the collapsed Completed group, and tapping its circle there puts it
  // back where it was.
  @MainActor
  func testCompletesATaskAndPutsItBack() throws {
    let app = XCUIApplication.honeydo()
    app.choose("Alex")
    for title in ["Wash the car", "Water the plants", "Clean the gutters"] { app.addTask(title) }
    app.buttons["Complete Water the plants"].tap()
    let completed = app.buttons["Completed (1)"]
    XCTAssertTrue(completed.waitForExistence(timeout: 10))
    app.waitForTasks(["Clean the gutters", "Wash the car"])
    XCTAssertGreaterThan(completed.frame.minY, app.task("Wash the car").frame.maxY)

    completed.tap()
    app.waitForTasks(["Clean the gutters", "Wash the car", "Water the plants"])
    try app.performHoneydoAudit()
    app.buttons["Put Back Water the plants"].tap()
    XCTAssertTrue(completed.waitForNonExistence(timeout: 10))
    app.waitForTasks(["Clean the gutters", "Water the plants", "Wash the car"])
  }
}
