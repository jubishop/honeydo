import XCTest

// A Monday.
private var noon: Date? {
  Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 12))
}

final class UntilDoneTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  // A task with no dates asks when its reminders begin, which the due time says once it has one.
  @MainActor
  func testRemindsUntilItIsDone() throws {
    let app = XCUIApplication.honeydo(now: try XCTUnwrap(noon))
    app.choose("Alex")
    // Return ends typing, whose keyboard would cover much of the form.
    app.startTask("Water the plants\n")
    app.flip("Until it's done")
    app.expectFooter("Reminds you today at 1:00 PM, then every day until it's done.")
    XCTAssertEqual(app.formRow("First").label, clock("First, Today at 1:00 PM"))
    app.reveal(app.formRow("First"))
    app.formRow("First").tap()
    let hour = app.pickerWheels.element(boundBy: 1)
    app.reveal(hour)
    hour.adjust(toPickerWheelValue: "3")
    app.expectFooter("Reminds you today at 3:00 PM, then every day until it's done.")
    XCTAssertEqual(app.formRow("First").label, clock("First, Today at 3:00 PM"))
    app.formRow("First").tap()

    app.setInterval(2, "hours", of: "Remind every")
    app.expectFooter(
      "Reminds you today at 3:00 PM, then every 2 hours until it's done."
        + " It pauses from 10:00 PM to 8:00 AM."
    )
    XCTAssertEqual(app.formRow("Remind every").label, "Remind every, 2 hours")
    app.formRow("Remind every").tap()
    app.scroll(app.formRow("Remind every"), to: 600)
    XCTAssertEqual(app.pickerWheels.count, 2)
    try app.performHoneydoFormAudit()
    app.formRow("Remind every").tap()

    app.swipeDown()
    app.flip("Due Date")
    app.flip("Due Time")
    app.reveal(app.formRow("Remind every"))
    XCTAssertFalse(app.formRow("First").exists)
    app.finishForm("Add")
    app.edit("Water the plants")
    XCTAssertEqual(app.formSwitch("Until it's done").text, "1")
    XCTAssertEqual(app.formRow("Remind every").label, "Remind every, 2 hours")
    app.flip("Until it's done")
    XCTAssertFalse(app.formRow("Remind every").exists)
    app.finishForm("Save")
    app.edit("Water the plants")
    XCTAssertEqual(app.formSwitch("Until it's done").text, "0")
  }
}

final class UntilDoneLargestTextTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  func testEveryRowShows() throws {
    let app = XCUIApplication.honeydo(
      now: try XCTUnwrap(noon),
      textSize: .accessibilityExtraExtraExtraLarge
    )
    app.choose("Alex")
    app.startTask("Water the plants\n")
    app.flip("Until it's done")
    app.reveal(app.formRow("First"))
    app.setInterval(2, "hours", of: "Remind every")
    app.formRow("Remind every").tap()
    app.scroll(app.formRow("Remind every"), to: 300)
    XCTAssertEqual(app.pickerWheels.count, 2)
    try app.performHoneydoFormAudit()
    app.expectFooter(
      "Reminds you today at 1:00 PM, then every 2 hours until it's done."
        + " It pauses from 10:00 PM to 8:00 AM."
    )
    app.finishForm("Add")
  }
}

// The text as the app shows it, with a narrow space that doesn't break in each time of day.
private func clock(_ text: String) -> String {
  text.replacing(" AM", with: "\u{202F}AM").replacing(" PM", with: "\u{202F}PM")
}

extension XCUIApplication {
  // One of the form's rows that open a picker beneath them, by its label.
  @MainActor
  fileprivate func formRow(_ label: String) -> XCUIElement {
    buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(label),")).firstMatch
  }

  // The words under the form's reminders, which can be below the screen.
  @MainActor
  fileprivate func expectFooter(_ text: String) {
    reveal(staticTexts[clock(text)])
  }
}
