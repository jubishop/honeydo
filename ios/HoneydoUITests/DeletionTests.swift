import XCTest

// Deleting asks first, and a deleted task can be put back, or permanently deleted, which asks again.
final class DeletionTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  func testDeletesTasksOnOnesOwnListAndPutsThemBack() throws {
    let app = XCUIApplication.honeydo()
    app.choose("Alex")
    for title in ["Wash the car", "Water the plants"] { app.addTask(title) }
    app.askToDelete("Water the plants")
    XCTAssertTrue(app.staticTexts["Either of you can put it back for 30 days."].exists)
    app.cancelDeletion("Water the plants")
    app.edit("Wash the car")
    app.askToDelete("Wash the car", inForm: true)
    app.cancelDeletion("Wash the car")
    // It has no next one to skip to.
    XCTAssertFalse(app.buttons["Skip"].exists)
    XCTAssertTrue(app.navigationBars["Edit Task"].exists)
    app.finishForm("Save")
    app.waitForTasks(["Water the plants", "Wash the car"])
    XCTAssertFalse(app.buttons["Recently Deleted (1)"].exists)

    app.delete("Water the plants")
    app.waitForTasks(["Wash the car"])
    app.buttons["Complete Wash the car"].tap()
    app.buttons["Completed (1)"].tap()
    app.edit("Wash the car")
    app.delete("Wash the car", inForm: true)
    let deleted = app.buttons["Recently Deleted (2)"]
    XCTAssertTrue(deleted.waitForExistence(timeout: 10))
    XCTAssertFalse(app.staticTexts["No Tasks"].exists)
    deleted.tap()
    for title in ["Wash the car", "Water the plants"] {
      XCTAssertTrue(app.deletedTask(title).waitForExistence(timeout: 10))
      XCTAssertEqual(app.deletedTask(title).text, "30 days left")
    }
    XCTAssertLessThan(
      app.deletedTask("Wash the car").frame.maxY,
      app.deletedTask("Water the plants").frame.minY
    )
    try app.performHoneydoAudit()

    app.buttons["Put Back Water the plants"].tap()
    app.waitForTasks(["Water the plants"])
    app.buttons["Put Back Wash the car"].tap()
    XCTAssertTrue(app.buttons["Completed (1)"].waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["Recently Deleted (1)"].exists)
  }

  // On the other person's list, it says who deleted a task. One still to start goes back to wait.
  @MainActor
  func testDeletesTasksOnTheOtherListAndPutsThemBack() throws {
    let app = XCUIApplication.honeydo(server: "sample-tasks")
    app.choose("Alex")
    app.show("Sam's")
    app.askToDelete("Book the dentist")
    XCTAssertTrue(app.staticTexts["Either of you can put it back for 30 days."].exists)
    app.cancelDeletion("Book the dentist")
    app.waitForTasks(["Book the dentist"])
    app.delete("Book the dentist")
    app.buttons["Upcoming (1)"].tap()
    app.edit("Plan the garden")
    app.delete("Plan the garden", inForm: true)
    app.buttons["Recently Deleted (2)"].tap()
    XCTAssertTrue(app.deletedTask("Book the dentist").waitForExistence(timeout: 10))
    XCTAssertEqual(app.deletedTask("Book the dentist").text, "Deleted by you, 30 days left")
    try app.performHoneydoAudit()

    app.buttons["Put Back Book the dentist"].tap()
    app.waitForTasks(["Book the dentist"])
    XCTAssertEqual(app.task("Book the dentist").text, "Has a photo")
    app.buttons["Put Back Plan the garden"].tap()
    XCTAssertTrue(app.buttons["Upcoming (1)"].waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["Recently Deleted (1)"].exists)
  }

  // The group goes with its last task.
  @MainActor
  func testPermanentlyDeletesDeletedTasks() throws {
    let app = XCUIApplication.honeydo()
    app.choose("Alex")
    app.addTask("Wash the car")
    app.addTask("Buy a gift", isPrivate: true)
    for title in ["Wash the car", "Buy a gift"] { app.delete(title) }
    app.buttons["Recently Deleted (2)"].tap()
    app.askToPermanentlyDelete("Wash the car")
    XCTAssertTrue(app.staticTexts["Neither of you can put it back."].exists)
    try app.performHoneydoAudit()
    app.alerts.buttons["Cancel"].tap()
    XCTAssertTrue(app.permanentDeletionQuestion("Wash the car").waitForNonExistence(timeout: 10))
    XCTAssertTrue(app.buttons["Recently Deleted (2)"].exists)

    app.askToPermanentlyDelete("Wash the car")
    app.alerts.buttons["Delete"].tap()
    XCTAssertTrue(app.buttons["Recently Deleted (1)"].waitForExistence(timeout: 10))
    XCTAssertFalse(app.deletedTask("Wash the car").exists)
    XCTAssertTrue(app.deletedTask("Buy a gift").exists)
    try app.performHoneydoAudit()
    app.askToPermanentlyDelete("Buy a gift")
    XCTAssertTrue(app.staticTexts["You can't put it back."].exists)
    app.alerts.buttons["Delete"].tap()
    XCTAssertTrue(app.staticTexts["No Tasks"].waitForExistence(timeout: 10))
    XCTAssertFalse(app.deletedTask("Buy a gift").exists)
  }
}

extension XCUIApplication {
  // Leaves the task the question is about as it was.
  @MainActor
  fileprivate func cancelDeletion(_ title: String) {
    alerts.buttons["Cancel"].tap()
    XCTAssertTrue(deletionQuestion(title).waitForNonExistence(timeout: 10))
  }

  // Swipes a deleted task's row to permanently delete it, which asks first.
  @MainActor
  fileprivate func askToPermanentlyDelete(_ title: String) {
    XCTAssertTrue(deletedTask(title).waitForExistence(timeout: 10))
    deletedTask(title).swipeLeft()
    buttons["Delete"].tap()
    XCTAssertTrue(permanentDeletionQuestion(title).waitForExistence(timeout: 10))
  }

  @MainActor
  fileprivate func permanentDeletionQuestion(_ title: String) -> XCUIElement {
    alerts["Permanently delete \u{201C}\(title)\u{201D}?"]
  }
}
