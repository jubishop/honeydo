import XCTest

final class PrivateTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  // The option goes with the form's list, since only a task on one's own can be private.
  @MainActor
  func testHidesATaskAndShowsItAgain() throws {
    let app = XCUIApplication.honeydo()
    app.choose("Alex")
    app.startTask("Buy a gift")
    app.putOnList("Sam's")
    XCTAssertTrue(app.switches["Private"].waitForNonExistence(timeout: 10))
    app.putOnList("Mine")
    app.flip("Private")
    app.finishForm("Add")
    app.waitForTasks(["Buy a gift"])
    XCTAssertEqual(app.task("Buy a gift").text, "Private")
    try app.performHoneydoAudit()

    app.edit("Buy a gift")
    app.flip("Private")
    app.finishForm("Save")
    XCTAssertTrue(app.task("Buy a gift").wait(for: \.text, toEqual: "", timeout: 10))
  }

  // Assigning a private task shows it to the other person.
  @MainActor
  func testAnAssignedTaskIsNoLongerPrivate() throws {
    let app = XCUIApplication.honeydo()
    app.choose("Alex")
    app.addTask("Buy a gift", isPrivate: true)
    app.edit("Buy a gift")
    app.putOnList("Sam's")
    app.finishForm("Assign")
    app.show("Sam's")
    app.waitForTasks(["Buy a gift"])
    XCTAssertEqual(app.task("Buy a gift").text, "From you")
  }
}
