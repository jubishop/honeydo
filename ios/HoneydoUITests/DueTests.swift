import XCTest

final class DueTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  // A date is overdue once it passes, and a time once it does, wherever the task is.
  @MainActor
  func testShowsWhenTasksAreDueAndOverdue() throws {
    let noon = try XCTUnwrap(
      Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 12))
    )
    let app = XCUIApplication.honeydo(now: noon)
    app.choose("Alex")
    app.startTask("Pay the water bill")
    app.flip("Due Date")
    app.finishForm("Add")
    XCTAssertTrue(app.task("Pay the water bill").waitForExistence(timeout: 10))
    XCTAssertEqual(app.task("Pay the water bill").text, "Due Today")

    app.startTask("Call the plumber")
    app.flip("Due Date")
    app.flip("Due Time")
    app.finishForm("Add")
    let one = noon.addingTimeInterval(3600).formatted(date: .omitted, time: .shortened)
    XCTAssertTrue(app.task("Call the plumber").waitForExistence(timeout: 10))
    XCTAssertEqual(app.task("Call the plumber").text, "Due Today, \(one)")

    app.terminate()
    let afternoon = XCUIApplication.honeydo(fresh: false, now: noon.addingTimeInterval(2 * 3600))
    XCTAssertTrue(afternoon.task("Call the plumber").waitForExistence(timeout: 10))
    XCTAssertEqual(afternoon.task("Call the plumber").text, "Overdue: Today, \(one)")
    XCTAssertEqual(afternoon.task("Pay the water bill").text, "Due Today")
    try afternoon.performHoneydoAudit()

    afternoon.terminate()
    let tomorrow = XCUIApplication.honeydo(fresh: false, now: noon.addingTimeInterval(86_400))
    XCTAssertTrue(tomorrow.task("Pay the water bill").waitForExistence(timeout: 10))
    XCTAssertEqual(tomorrow.task("Pay the water bill").text, "Overdue: Yesterday")

    // Without its time, a task is due that day, and without its date, whenever.
    tomorrow.edit("Call the plumber")
    try tomorrow.performHoneydoAudit(pushedOff: [
      "Due Time", "Time", "Private", "Sam can't see a private task.", "Delete Task",
    ])
    tomorrow.flip("Due Time")
    tomorrow.finishForm("Save")
    XCTAssertTrue(
      tomorrow.task("Call the plumber")
        .wait(for: \.text, toEqual: "Overdue: Yesterday", timeout: 10)
    )
    tomorrow.edit("Call the plumber")
    tomorrow.flip("Due Date")
    tomorrow.finishForm("Save")
    XCTAssertTrue(tomorrow.task("Call the plumber").wait(for: \.text, toEqual: "", timeout: 10))
  }
}
