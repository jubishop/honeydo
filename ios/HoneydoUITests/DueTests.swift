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
      "Start Date", "Due Date", "Date", noon.formatted(.dateTime.month().day().year()), "Due Time",
      "Time", one, "Repeat", "Notify", "When it starts", "Add a start time to use this.",
      "When it's due", "At another time",
      "Private", "Sam can't see a private task.", "Delete Task",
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

  // A picker opens in the form, and the keyboard stays away once it closes, since bringing that back
  // can deadlock the app.
  @MainActor
  func testPicksADateAndTimeWhileTyping() throws {
    let noon = try XCTUnwrap(
      Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 12))
    )
    let app = XCUIApplication.honeydo(now: noon)
    app.choose("Alex")
    app.startTask("Call the plumber")
    app.flip("Due Date")
    app.togglePicker("Date")
    app.datePickers.buttons["Wednesday, June 3"].tap()
    app.togglePicker("Date")
    XCTAssertFalse(app.keyboards.firstMatch.waitForExistence(timeout: 2))

    app.flip("Due Time")
    // The note is above what flipping the switch scrolled to.
    app.swipeDown()
    app.note.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
    app.togglePicker("Time")
    app.pickerWheels.firstMatch.adjust(toPickerWheelValue: "10")
    app.togglePicker("Time")
    XCTAssertFalse(app.keyboards.firstMatch.waitForExistence(timeout: 2))

    app.finishForm("Add")
    let ten = try XCTUnwrap(Calendar.current.date(byAdding: .hour, value: 46, to: noon))
    let time = ten.formatted(date: .omitted, time: .shortened)
    XCTAssertTrue(app.task("Call the plumber").waitForExistence(timeout: 10))
    XCTAssertEqual(app.task("Call the plumber").text, "Due Wed, Jun 3, \(time)")
  }
}

extension XCUIApplication {
  // Taps the row that opens or closes the form's date or time picker, which ends typing.
  @MainActor
  fileprivate func togglePicker(_ name: String) {
    let opens = datePickers.count == 0
    let row = buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name + ",")).firstMatch
    reveal(row)
    row.tap()
    if opens {
      XCTAssertTrue(datePickers.firstMatch.waitForExistence(timeout: 10))
    } else {
      XCTAssertTrue(datePickers.firstMatch.waitForNonExistence(timeout: 10))
    }
    XCTAssertTrue(keyboards.firstMatch.waitForNonExistence(timeout: 10))
  }
}
