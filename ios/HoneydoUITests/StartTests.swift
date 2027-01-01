import XCTest

final class StartTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  // Until it starts, a task waits in a collapsed group that says when it will. Then it is on top of the
  // list, and says when it is due.
  @MainActor
  func testATaskWaitsInUpcomingUntilItStarts() throws {
    let noon = try XCTUnwrap(
      Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 12))
    )
    let app = XCUIApplication.honeydo(now: noon)
    app.choose("Alex")
    app.addTask("Wash the car")
    app.startTask("Hang the shelves")
    app.pickStart("On a Date")
    app.finishForm("Add")
    let upcoming = app.buttons["Upcoming (1)"]
    XCTAssertTrue(upcoming.waitForExistence(timeout: 10))
    app.waitForTasks(["Wash the car"])
    XCTAssertGreaterThan(upcoming.frame.minY, app.task("Wash the car").frame.maxY)
    upcoming.tap()
    app.waitForTasks(["Wash the car", "Hang the shelves"])
    XCTAssertEqual(app.task("Hang the shelves").text, "Starts Tomorrow")
    try app.performHoneydoAudit()

    app.edit("Hang the shelves")
    let whenStarts = app.formSwitch("When it starts, Add a start time to use this.")
    XCTAssertFalse(whenStarts.isEnabled)
    app.flip("Start Time")
    app.flip("Due Date")
    app.flip("When it starts")
    app.finishForm("Save")
    let nine = noon.addingTimeInterval(21 * 3600)
    let time = nine.formatted(date: .omitted, time: .shortened)
    XCTAssertTrue(
      app.task("Hang the shelves")
        .wait(for: \.text, toEqual: "Starts Tomorrow, \(time)", timeout: 10)
    )

    app.terminate()
    let tomorrow = XCUIApplication.honeydo(fresh: false, now: nine)
    tomorrow.waitForTasks(["Hang the shelves", "Wash the car"])
    XCTAssertEqual(tomorrow.task("Hang the shelves").text, "Due Today")
    XCTAssertFalse(tomorrow.buttons["Upcoming (1)"].exists)
    tomorrow.edit("Hang the shelves")
    XCTAssertEqual(tomorrow.formSwitch("When it starts").text, "1")
  }

  // The form's pickers offer no start after the due date, and no due date before the start.
  @MainActor
  func testTheStartIsNeverAfterTheDueDate() throws {
    let noon = try XCTUnwrap(
      Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 12))
    )
    let app = XCUIApplication.honeydo(now: noon)
    app.choose("Alex")
    app.startTask("Hang the shelves")
    app.pickStart("On a Date")
    app.flip("Start Time")
    app.flip("Due Date")
    let dates = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Date,'"))
    XCTAssertEqual(dates.count, 2)
    XCTAssertEqual(dates.element(boundBy: 0).label, dates.element(boundBy: 1).label)

    dates.element(boundBy: 1).tap()
    let days = app.datePickers.buttons
    XCTAssertTrue(days["Thursday, June 4"].waitForExistence(timeout: 10))
    XCTAssertFalse(days["Monday, June 1"].isEnabled)
    XCTAssertTrue(days["Tuesday, June 2"].isEnabled)
    days["Thursday, June 4"].tap()
    dates.element(boundBy: 1).tap()
    XCTAssertTrue(app.datePickers.firstMatch.waitForNonExistence(timeout: 10))

    // The start is above what the due date scrolled to.
    app.swipeDown()
    app.scroll(dates.element(boundBy: 0), to: 300)
    dates.element(boundBy: 0).tap()
    XCTAssertTrue(days["Thursday, June 4"].waitForExistence(timeout: 10))
    XCTAssertFalse(days["Friday, June 5"].isEnabled)
    days["Thursday, June 4"].tap()
    app.finishForm("Add")
    app.buttons["Upcoming (1)"].tap()
    app.waitForTasks(["Hang the shelves"])
    XCTAssertTrue(app.task("Hang the shelves").text.hasPrefix("Starts Thu, Jun 4"))
  }
}
