import XCTest

// The links in a task's note.
final class NoteTests: XCTestCase {
  @MainActor
  private var safari: XCUIApplication {
    XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
  }

  override func setUp() {
    continueAfterFailure = false
  }

  // A web address opens in Safari, over a form with unsaved changes and the cursor in its title. The
  // Simulator has no app for email, so the form says that the address there couldn't be opened.
  @MainActor
  func testOpensTheLinksOfACompletedTask() throws {
    let app = XCUIApplication.honeydo(server: "sample-tasks")
    app.choose("Alex")
    app.show("Sam's")
    app.buttons["Completed (1)"].tap()
    app.edit("Return the drill")
    try app.performHoneydoAudit(pushedOff: [
      "Sam's", "Checklist", "Add Item", "Add Photo", "Start Date", "Due Date", "Repeat",
      "Notify Sam", "When it starts", "Add a start time to use this.", "When it's due",
      "Add a due time to use this.", "At another time", "Delete Task",
    ])

    app.textFields["Title"].replaceText("Return the saw")
    app.tapNote(line: 0, of: 3, across: 0.2)
    XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 30))
    app.activate()
    XCTAssertTrue(app.textFields["Title"].waitForExistence(timeout: 10))
    XCTAssertEqual(app.textFields["Title"].text, "Return the saw")

    app.tapNote(line: 1, of: 3, across: 0.2)
    let failure = app.alerts["Something Went Wrong"]
    XCTAssertTrue(failure.waitForExistence(timeout: 10))
    XCTAssertTrue(failure.staticTexts["desk@toolshed.example couldn't be opened."].exists)
    failure.buttons["OK"].tap()
    app.finishForm("Save")
    XCTAssertTrue(app.task("Return the saw").waitForExistence(timeout: 10))
  }

  // A tap beside a link puts the cursor where it lands. While the cursor is in the note, a link is text
  // like the rest, and a tap on one moves the cursor there.
  @MainActor
  func testEditsTheNoteAroundALink() {
    let app = XCUIApplication.honeydo()
    app.choose("Alex")
    app.startTask("Sharpen the saw")
    app.note.tap()
    app.note.typeText("https://toolshed.example\nBefore noon")
    app.tapNote(line: 0, of: 2, across: 0.01)
    app.note.typeText("See ")
    XCTAssertEqual(app.note.text, "See https://toolshed.example\nBefore noon")

    app.textFields["Title"].tap()
    app.tapNote(line: 1, of: 2, across: 0.01)
    app.note.typeText("Call ")
    XCTAssertEqual(app.note.text, "See https://toolshed.example\nCall Before noon")

    app.textFields["Title"].tap()
    app.tapNote(line: 0, of: 2, across: 0.3)
    XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 30))
    app.activate()
    XCTAssertTrue(app.note.waitForExistence(timeout: 10))
    XCTAssertEqual(app.note.text, "See https://toolshed.example\nCall Before noon")
  }
}
