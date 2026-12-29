import XCTest

final class NotificationTests: XCTestCase {
  // The task Sam assigned Alex, among the sample tasks.
  private let cake = "5A000000-0000-4000-8000-000000000001"

  override func setUp() {
    continueAfterFailure = false
  }

  // Someone taps a notification while the app is closed, and its task opens, on its list.
  @MainActor
  func testATappedNotificationOpensItsTask() throws {
    let first = XCUIApplication.honeydo(server: "sample-tasks")
    first.choose("Sam")
    first.terminate()
    let app = XCUIApplication.honeydo(fresh: false, server: "sample-tasks", tapped: cake)
    XCTAssertTrue(app.navigationBars["Edit Task"].waitForExistence(timeout: 10))
    XCTAssertEqual(app.textFields["Title"].text, "Pick up the cake")
    app.navigationBars["Edit Task"].buttons["Cancel"].tap()
    XCTAssertTrue(app.listChoice("Alex's").waitForExistence(timeout: 10))
  }

  // Assigning a task offers every switch, and one of the person's own only those that remind them.
  // A due time turns on the one that needs it.
  @MainActor
  func testChoosesWhenATaskNotifies() throws {
    let noon = try XCTUnwrap(
      Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 12))
    )
    let app = XCUIApplication.honeydo(now: noon)
    app.choose("Alex")
    // Return ends typing, whose keyboard would cover much of the form.
    app.startTask("Pick up the cake\n")
    app.reveal(app.switches["Private"])
    XCTAssertTrue(app.staticTexts["Notify"].exists)
    XCTAssertFalse(app.switches["Right now"].exists)
    XCTAssertFalse(app.switches["When it's done"].exists)
    app.swipeDown()
    app.putOnList("Sam's")
    try app.performHoneydoAudit(pushedOff: [
      "Add Item", "Add Photo", "Start Date", "Due Date", "Repeat", "Notify Sam", "When it starts",
      "Add a start time to use this.", "When it's due", "Add a due time to use this.",
    ])
    app.reveal(app.staticTexts["Notify Sam"])
    let whenDue = app.formSwitch("When it's due, Add a due time to use this.")
    XCTAssertFalse(whenDue.isEnabled)
    XCTAssertEqual(whenDue.text, "0")
    app.flip("Due Date")
    app.flip("Due Time")
    XCTAssertEqual(app.formSwitch("When it's due").text, "1")
    app.flip("At another time")
    let time = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Time, Mon'")).firstMatch
    app.reveal(time)
    XCTAssertTrue(time.label.contains("1:00"), time.label)
    time.tap()
    let hour = app.pickerWheels.element(boundBy: 1)
    app.reveal(hour)
    hour.adjust(toPickerWheelValue: "3")
    XCTAssertTrue(time.label.contains("3:00"), time.label)
    time.tap()
    app.flip("Right now")
    app.flip("When it's done")
    app.finishForm("Assign")
    app.show("Sam's")
    app.edit("Pick up the cake")
    XCTAssertEqual(app.formSwitch("When it's due").text, "1")
    XCTAssertEqual(app.formSwitch("At another time").text, "1")
    XCTAssertFalse(app.switches["Right now"].exists)
    XCTAssertFalse(app.switches["When it's done"].exists)
    app.flip("When it's due")
    app.finishForm("Save")
    app.edit("Pick up the cake")
    XCTAssertEqual(app.formSwitch("When it's due").text, "0")
  }
}
