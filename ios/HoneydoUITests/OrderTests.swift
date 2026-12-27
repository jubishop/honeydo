import XCTest

final class OrderTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  // Sorting puts the tasks with due dates on top, once: a task dragged afterward stays where it was
  // dropped, after a relaunch too.
  @MainActor
  func testSortsThenDrags() throws {
    let app = XCUIApplication.honeydo()
    app.choose("Alex")
    XCTAssertFalse(app.buttons["Sort by Due Date"].isEnabled)
    app.startTask("Pay the water bill")
    app.flip("Due Date")
    app.finishForm("Add")
    app.startTask("Call the plumber")
    app.flip("Due Date")
    app.flip("Due Time")
    app.finishForm("Add")
    for title in ["Wash the car", "Water the plants"] { app.addTask(title) }
    app.waitForTasks(["Water the plants", "Wash the car", "Call the plumber", "Pay the water bill"])

    app.buttons["Sort by Due Date"].tap()
    app.waitForTasks(["Call the plumber", "Pay the water bill", "Water the plants", "Wash the car"])
    app.drag("Wash the car", onto: "Pay the water bill")
    app.waitForTasks(["Call the plumber", "Wash the car", "Pay the water bill", "Water the plants"])
    app.drag("Call the plumber", onto: "Pay the water bill")
    let dragged = ["Wash the car", "Pay the water bill", "Call the plumber", "Water the plants"]
    app.waitForTasks(dragged)

    app.terminate()
    let again = XCUIApplication.honeydo(fresh: false)
    again.waitForTasks(dragged)
    // A tap still opens a row that can be dragged.
    again.edit("Water the plants")
  }

  // A task let go outside the list goes back, and the list, which holds still during a drag, follows
  // changes again.
  @MainActor
  func testADropOutsideTheListMovesNothing() throws {
    let app = XCUIApplication.honeydo()
    app.choose("Alex")
    for title in ["Wash the car", "Water the plants"] { app.addTask(title) }
    app.task("Wash the car")
      .press(
        forDuration: 1,
        thenDragTo: app.navigationBars.firstMatch,
        withVelocity: XCUIGestureVelocity(30),
        thenHoldForDuration: 0.5
      )
    app.waitForTasks(["Water the plants", "Wash the car"])
    app.buttons["Complete Water the plants"].tap()
    app.waitForTasks(["Wash the car"])
  }
}
