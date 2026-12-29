import XCTest

private let tuesdayNoon = DateComponents(
  calendar: .current,
  year: 2026,
  month: 12,
  day: 22,
  hour: 12
)

final class RepeatTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  // A week missed adds a turn, and checking one off, skipping one, and putting one back each move the
  // task by one.
  @MainActor
  func testDoesEveryTurnOfATaskThatWasMissed() throws {
    let start = try XCTUnwrap(tuesdayNoon.date)
    let app = XCUIApplication.honeydo(now: start)
    app.choose("Alex")
    app.startTask("Take out the trash")
    app.repeatTask("On a schedule")
    app.reveal(app.buttons["Tuesday"])
    XCTAssertTrue(app.buttons["Tuesday"].isSelected)
    app.expectSummary("Due every Tuesday.")
    app.pick("Do every one", for: "If one is missed")
    app.finishForm("Add")
    XCTAssertTrue(app.task("Take out the trash").waitForExistence(timeout: 10))
    XCTAssertEqual(app.task("Take out the trash").text, "Due Today, Repeats")

    app.terminate()
    let later = XCUIApplication.honeydo(fresh: false, now: start.addingTimeInterval(7 * 86_400))
    let trash = later.task("Take out the trash")
    XCTAssertTrue(trash.waitForExistence(timeout: 10))
    XCTAssertEqual(trash.text, "Overdue: Tue, Dec 22, 2 to do, Repeats")
    try later.auditRepeat()
    later.buttons["Complete Take out the trash"].tap()
    XCTAssertTrue(trash.wait(for: \.text, toEqual: "Due Today, Repeats", timeout: 10))

    later.askToSkip("Take out the trash")
    XCTAssertTrue(later.staticTexts["The next one is due Tue, Jan 5."].exists)
    later.alerts.buttons["Skip"].tap()
    XCTAssertTrue(trash.wait(for: \.text, toEqual: "Due Jan 5, 2027, Repeats", timeout: 10))

    later.buttons["Completed (1)"].tap()
    let putBack = later.buttons["Put Back Take out the trash"]
    XCTAssertTrue(putBack.waitForExistence(timeout: 10))
    let done = later.buttons.matching(identifier: "task")
      .matching(NSPredicate(format: "value == 'Done Today, Repeats'"))
      .firstMatch
    XCTAssertTrue(done.exists)
    try later.auditRepeat()
    putBack.tap()
    XCTAssertTrue(
      trash.wait(for: \.text, toEqual: "Overdue: Tue, Dec 22, 2 to do, Repeats", timeout: 10)
    )
    XCTAssertFalse(putBack.exists)
    XCTAssertFalse(later.buttons["Recently Deleted (1)"].exists)
  }

  // A project's form has Skip too, and the audit misreads a task's form wherever that shows, since its
  // Schedule row makes it longer.
  @MainActor
  func testAProjectsFormShowsSkip() throws {
    let app = XCUIApplication.honeydo(now: try XCTUnwrap(tuesdayNoon.date))
    app.choose("Alex")
    app.startTask("Open the cabin")
    app.buttons["Project"].tap()
    app.repeatTask("After it's done")
    app.finishForm("Add")
    app.openProject("Open the cabin")
    app.buttons["Edit Project"].tap()
    app.reveal(app.buttons["Skip"])
    // This leaves the form's last row, which the audit misreads, just below the screen.
    app.scroll(app.buttons["Skip"], to: 860)
    try app.auditRepeat()
  }

  // The task's form tells each time it was done, and skips a turn, which adds nothing to that. Deleting the
  // task takes the history along, and putting it back brings that back.
  @MainActor
  func testTheFormShowsTheHistoryAndSkipsATurn() throws {
    let app = XCUIApplication.honeydo(now: try XCTUnwrap(tuesdayNoon.date))
    app.choose("Alex")
    app.startTask("Water the plants")
    app.repeatTask("After it's done")
    app.finishForm("Add")

    let complete = app.buttons["Complete Water the plants"]
    XCTAssertTrue(complete.waitForExistence(timeout: 10))
    complete.tap()
    let plants = app.task("Water the plants")
    XCTAssertTrue(plants.wait(for: \.text, toEqual: "Due Tue, Dec 29, Repeats", timeout: 10))
    complete.tap()
    app.edit("Water the plants")
    let history = app.buttons["History, Done 2 times"]
    XCTAssertTrue(history.waitForExistence(timeout: 10))
    history.tap()
    XCTAssertTrue(app.navigationBars["Done 2 times"].waitForExistence(timeout: 10))
    XCTAssertEqual(app.staticTexts.matching(identifier: "Dec 22, 2026").count, 2)
    try app.auditRepeat()
    app.navigationBars.buttons.firstMatch.tap()
    XCTAssertTrue(app.navigationBars["Edit Task"].waitForExistence(timeout: 10))

    // Skipped before its day, it counts from that.
    app.askToSkip("Water the plants", inForm: true)
    XCTAssertTrue(app.staticTexts["The next one is due Tue, Jan 5."].exists)
    app.alerts.buttons["Skip"].tap()
    XCTAssertTrue(plants.wait(for: \.text, toEqual: "Due Jan 5, 2027, Repeats", timeout: 10))
    app.edit("Water the plants")
    XCTAssertTrue(app.buttons["History, Done 2 times"].waitForExistence(timeout: 10))
    app.finishForm("Save")

    plants.swipeLeft()
    XCTAssertTrue(app.buttons["Skip"].waitForExistence(timeout: 10))
    // Laying the screen out at other text sizes closes the row.
    try app.performHoneydoAudit()
    // In the form, large text moves the button that asked off the screen, which closes its question.
    app.askToSkip("Water the plants")
    try app.performHoneydoAudit()
    app.alerts.buttons["Cancel"].tap()
    app.askToDelete("Water the plants")
    let message = "No more will come. Either of you can put it back for 30 days."
    XCTAssertTrue(app.staticTexts[message].exists)
    try app.performHoneydoAudit()
    app.alerts.buttons["Delete Task"].tap()
    XCTAssertTrue(plants.waitForNonExistence(timeout: 10))
    XCTAssertFalse(app.buttons["Completed (1)"].exists)
    app.buttons["Recently Deleted (1)"].tap()
    app.buttons["Put Back Water the plants"].tap()
    XCTAssertTrue(plants.wait(for: \.text, toEqual: "Due Jan 5, 2027, Repeats", timeout: 10))
    XCTAssertTrue(app.buttons["Completed (1)"].exists)
  }

  // Each entry of the history unfolds the items that its turn had.
  @MainActor
  func testTheHistoryShowsWhatWasCheckedOff() throws {
    let app = XCUIApplication.honeydo(
      now: try XCTUnwrap(tuesdayNoon.date),
      server: "sample-tasks"
    )
    app.choose("Alex")
    app.openHistoryOfTheGarden()
    let done = app.historyEntry("Dec 17, 2026")
    let missed = app.historyEntry("Dec 14, 2026")
    XCTAssertEqual(done.text, "2 of 3 done, collapsed")
    XCTAssertEqual(missed.text, "1 of 2 done, not finished, collapsed")
    XCTAssertFalse(app.staticTexts["Weed"].exists)
    missed.tap()
    XCTAssertTrue(
      missed.wait(for: \.text, toEqual: "1 of 2 done, not finished, expanded", timeout: 10)
    )
    XCTAssertTrue(app.staticTexts["Weed"].exists)
    XCTAssertEqual(done.text, "2 of 3 done, collapsed")
    try app.performHoneydoAudit()
  }
}

final class RepeatFormTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  // Picking days moves the task to the first of them.
  @MainActor
  func testPicksDaysOfTheWeekAndMonth() throws {
    let app = XCUIApplication.honeydo(now: try XCTUnwrap(tuesdayNoon.date))
    app.choose("Alex")
    app.startTask("Change the filters")
    app.repeatTask("On a schedule")
    app.reveal(app.buttons["Friday"])
    app.buttons["Friday"].tap()
    app.expectSummary("Due every Tuesday and Friday.")
    app.scrollRepeat(to: 620)
    try app.auditRepeat()

    app.setInterval(1, "month")
    app.reveal(app.buttons["Last day"])
    app.buttons["Last day"].tap()
    app.buttons["22"].tap()
    app.expectSummary("Due on the last day of every month.")
    app.scrollRepeat(to: 480)
    XCTAssertTrue(app.buttons["Date, Dec 31, 2026"].exists)
    try app.auditRepeat()
    app.finishForm("Add")
    XCTAssertEqual(app.task("Change the filters").text, "Due Thu, Dec 31, Repeats")
  }
}

final class LargestTextTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  // Each choice has a row of the form, where a menu's button would cut it short.
  @MainActor
  func testTheFormShowsEveryChoice() throws {
    let app = XCUIApplication.honeydo(
      now: try XCTUnwrap(tuesdayNoon.date),
      textSize: .accessibilityExtraExtraExtraLarge
    )
    app.choose("Alex")
    app.startTask("Change the filters")
    for list in ["Mine", "Sam's"] { app.pickRow(list) }
    app.repeatTask("On a schedule")
    for choice in ["Keep it overdue", "Move to the new date", "Do every one"] {
      app.pickRow(choice)
    }
    app.finishForm("Assign")
  }
}

final class RepeatYearlyTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  func testPicksDatesOfTheYearThenAnInterval() throws {
    let app = XCUIApplication.honeydo(now: try XCTUnwrap(tuesdayNoon.date))
    app.choose("Alex")
    app.startTask("Change the filters")
    app.repeatTask("On a schedule")
    app.setInterval(2, "years")
    app.reveal(app.buttons["Add Date"])
    app.buttons["Add Date"].tap()
    app.reveal(app.datePickers.firstMatch)
    app.datePickers.buttons["Thursday, December 24"].tap()
    app.expectSummary("Due every 2 years on December 22 and December 24.")
    app.finishForm("Add")
    XCTAssertEqual(app.task("Change the filters").text, "Due Today, Repeats")

    // Opened again, since the audit finds the text of a calendar that has closed clipped.
    app.edit("Change the filters")
    app.expectSummary("Due every 2 years on December 22 and December 24.")
    app.scrollRepeat(to: 460)
    try app.auditRepeat()
    app.buttons["Remove Dec 22"].tap()
    app.expectSummary("Due every 2 years on December 24.")
    XCTAssertFalse(app.buttons["Remove Dec 24"].exists)

    app.segmentedControls.buttons["After it's done"].tap()
    app.setInterval(3, "years")
    app.expectSummary("Due 3 years after it's checked off.")
    XCTAssertFalse(app.buttons["Add Date"].exists)
    app.scrollRepeat(to: 420)
    try app.auditRepeat()
    app.finishForm("Save")
    XCTAssertTrue(
      app.task("Change the filters")
        .wait(for: \.text, toEqual: "Due Thu, Dec 24, Repeats", timeout: 10)
    )
  }
}

extension XCUIApplication {
  // Ends typing, and has the form's task repeat this way.
  @MainActor
  fileprivate func repeatTask(_ way: String) {
    typeText("\n")
    XCTAssertTrue(keyboards.firstMatch.waitForNonExistence(timeout: 10))
    let choice = segmentedControls.buttons[way]
    reveal(choice)
    choice.tap()
    // The due date that a schedule adds can push it off the screen.
    reveal(choice)
    XCTAssertTrue(choice.wait(for: \.isSelected, toEqual: true, timeout: 10))
  }

  // Opens the row of the interval between turns, sets its wheels, and closes it.
  @MainActor
  func setInterval(_ number: Int, _ unit: String) {
    let row =
      buttons.matching(
        NSPredicate(format: "label BEGINSWITH 'Every,' OR label BEGINSWITH 'After,'")
      )
      .firstMatch
    reveal(row)
    row.tap()
    XCTAssertTrue(pickerWheels.firstMatch.waitForExistence(timeout: 10))
    // The unit's name follows the number, so the number comes first.
    pickerWheels.element(boundBy: 0).adjust(toPickerWheelValue: String(number))
    pickerWheels.element(boundBy: 1).adjust(toPickerWheelValue: unit)
    row.tap()
    XCTAssertTrue(pickerWheels.firstMatch.waitForNonExistence(timeout: 10))
  }

  // Chooses from the menu of one of the form's rows.
  @MainActor
  fileprivate func pick(_ choice: String, for row: String) {
    let menu = buttons.matching(NSPredicate(format: "label BEGINSWITH %@", row)).firstMatch
    reveal(menu)
    menu.tap()
    XCTAssertTrue(buttons[choice].waitForExistence(timeout: 10))
    buttons[choice].tap()
  }

  // Chooses one of the form's rows.
  @MainActor
  fileprivate func pickRow(_ choice: String) {
    let row = collectionViews.buttons[choice].firstMatch
    reveal(row)
    row.tap()
    XCTAssertTrue(row.wait(for: \.isSelected, toEqual: true, timeout: 10))
  }

  // The words under the form's Repeat section, which can be below the screen.
  @MainActor
  func expectSummary(_ text: String, line: UInt = #line) {
    reveal(staticTexts[text])
    XCTAssertTrue(staticTexts[text].waitForExistence(timeout: 10), line: line)
  }

  // Scrolls the form until its choice of how to repeat is at this height.
  @MainActor
  func scrollRepeat(to height: CGFloat) {
    scroll(segmentedControls.buttons["Never"], to: height)
  }

  @MainActor
  fileprivate func auditRepeat() throws {
    let below = [
      "Date", "Every", "After", "Schedule", "This task", "If one is missed", "Keep it overdue",
      "Move to the new date", "Do every one", "Remove", "Add Date", "Notify", "When it starts",
      "Add a start time to use this.", "When it's due", "Add a due time to use this.",
      "At another time", "Private", "Sam can't see a private task.",
      "Sam can't see a private project.", "Skip", "Delete Task",
    ]
    // The summary, the dates, and the interval, such as "3 years".
    let words = staticTexts.allElementsBoundByIndex.map(\.label)
      .filter { $0.hasPrefix("Due ") || $0.hasPrefix("Dec ") || $0.first?.isNumber == true }
    try performHoneydoAudit(pushedOff: Set(below + words))
  }
}
