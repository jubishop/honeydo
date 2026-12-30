import XCTest

private let bathroom = "Clean the bathroom"
private let kitchen = "Clean the kitchen"

private let tuesdayNoon = DateComponents(
  calendar: .current,
  year: 2026,
  month: 12,
  day: 22,
  hour: 12
)

// Tasks whose check-off schedules another.
final class ScheduleTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  // Each comes 3 days after the other, however often they are done, skipped, or put back.
  @MainActor
  func testTwoChoresTakeTurns() throws {
    let app = XCUIApplication.honeydo(now: try XCTUnwrap(tuesdayNoon.date))
    app.choose("Alex")
    app.addTask(bathroom)
    app.addTask(kitchen)
    app.edit(kitchen)
    app.schedule(bathroom)
    app.expectSummary(
      "\(bathroom) starts 3 days after this is checked off. Nothing comes after \(bathroom)."
    )
    app.finishForm("Save")
    app.waitForTasks([kitchen, bathroom])

    app.buttons["Upcoming (1)"].tap()
    let first = app.template(bathroom)
    XCTAssertTrue(first.waitForExistence(timeout: 10))
    XCTAssertEqual(first.text, "3 days after \(kitchen), Template")
    first.tap()
    XCTAssertTrue(app.navigationBars["Edit Template"].waitForExistence(timeout: 10))
    app.schedule(kitchen)
    app.expectSummary("\(kitchen) starts 3 days after this is checked off. They go around.")
    app.finishForm("Save")
    XCTAssertTrue(app.buttons["Upcoming (2)"].waitForExistence(timeout: 10))
    XCTAssertEqual(app.template(kitchen).text, "3 days after \(bathroom), Template")
    try app.performHoneydoAudit()

    app.delete(bathroom)
    app.buttons["Complete \(kitchen)"].tap()
    XCTAssertTrue(app.buttons["Upcoming (3)"].waitForExistence(timeout: 10))
    XCTAssertEqual(app.task(bathroom).text, "Starts Fri, Dec 25, Comes again")
    app.buttons["Completed (1)"].tap()
    app.buttons["Put Back \(kitchen)"].tap()
    XCTAssertTrue(app.buttons["Upcoming (2)"].waitForExistence(timeout: 10))
    app.buttons["Complete \(kitchen)"].tap()
    XCTAssertTrue(app.buttons["Upcoming (3)"].waitForExistence(timeout: 10))

    app.askToSkip(bathroom)
    app.alerts.buttons["Skip"].tap()
    XCTAssertTrue(app.buttons["Complete \(bathroom)"].waitForNonExistence(timeout: 10))
    XCTAssertEqual(app.task(kitchen).text, "Starts Mon, Dec 28, Comes again")
  }
}

final class ScheduleFormTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  // The list to pick from has both people's tasks, and a search.
  @MainActor
  func testPicksFromBothLists() throws {
    let app = XCUIApplication.honeydo(
      now: try XCTUnwrap(tuesdayNoon.date),
      server: "sample-tasks"
    )
    app.choose("Alex")
    app.addTask(kitchen)
    app.edit(kitchen)
    app.repeatAfterDone()
    app.openSchedule()
    XCTAssertTrue(app.choice("This task").isSelected)
    XCTAssertFalse(app.choice(kitchen).exists)
    XCTAssertEqual(
      app.choice("Return the drill").text,
      "Completed \u{00B7} https://toolshed.example/drills"
    )
    try app.performHoneydoAudit()
    let search = app.searchFields.firstMatch
    search.tap()
    search.typeText("dentist")
    XCTAssertTrue(app.choice("Return the drill").waitForNonExistence(timeout: 10))
    app.choice("Book the dentist").tap()
    XCTAssertTrue(app.navigationBars["Edit Task"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.buttons["Schedule, Book the dentist"].exists)
    app.expectSummary(
      "Book the dentist starts 1 week after this is checked off. "
        + "Nothing comes after Book the dentist."
    )
    app.scrollRepeat(to: 600)
    try app.performHoneydoFormAudit()
    app.finishForm("Save")
    app.show("Sam's")
    XCTAssertTrue(app.buttons["Upcoming (2)"].waitForExistence(timeout: 10))
  }

  // The form of an entry opens its template, whose form opens what schedules it.
  @MainActor
  func testOpensATemplateAndWhatSchedulesIt() throws {
    let app = XCUIApplication.honeydo(now: try XCTUnwrap(tuesdayNoon.date))
    app.choose("Alex")
    app.addTask(bathroom)
    app.addTask(kitchen)
    app.edit(kitchen)
    app.schedule(bathroom)
    app.finishForm("Save")

    app.edit(bathroom)
    let again = app.buttons["Comes Again"]
    XCTAssertEqual(again.text, "3 days after \(kitchen)")
    try app.performHoneydoFormAudit()
    again.tap()
    let template = app.navigationBars["Edit Template"]
    XCTAssertTrue(template.waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["Delete Task"].exists)
    try app.performHoneydoFormAudit()

    app.flip("Due Date")
    app.scroll(app.switches["Due Date"], to: 343)
    try app.performHoneydoFormAudit()
    let source = app.buttons["Starts 3 days after \(kitchen)"]
    for _ in 0..<4 where !source.isHittable { app.swipeDown() }
    source.tap()
    let question = app.alerts.firstMatch
    XCTAssertTrue(question.waitForExistence(timeout: 10))
    try app.performHoneydoAudit()
    question.buttons["Cancel"].tap()
    XCTAssertTrue(template.exists)
    source.tap()
    XCTAssertTrue(question.waitForExistence(timeout: 10))
    question.buttons["Close"].tap()
    XCTAssertTrue(app.navigationBars["Edit Task"].waitForExistence(timeout: 10))
    XCTAssertEqual(app.textFields["Title"].text, kitchen)
    app.finishForm("Cancel")
  }

  // A project's template opens as a project does, and nothing in it can be checked off.
  @MainActor
  func testChangesTheTasksOfAProjectsTemplate() throws {
    let app = XCUIApplication.honeydo(now: try XCTUnwrap(tuesdayNoon.date))
    app.choose("Alex")
    app.startTask("Spring cleaning")
    app.buttons["Project"].tap()
    app.finishForm("Add")
    app.addTask(kitchen)
    app.edit(kitchen)
    app.schedule("Spring cleaning")
    app.finishForm("Save")
    app.buttons["Upcoming (1)"].tap()
    app.template("Spring cleaning").tap()
    XCTAssertTrue(app.navigationBars["Spring cleaning"].waitForExistence(timeout: 10))
    app.addTask("Wash the windows")
    XCTAssertFalse(app.buttons["Complete Wash the windows"].exists)
    try app.performHoneydoAudit()
    app.edit("Wash the windows")
    app.reveal(app.buttons["Add Item"])
    app.buttons["Add Item"].tap()
    app.typeText("Frames")
    let item = app.textFields.matching(NSPredicate(format: "value == 'Frames'")).firstMatch
    XCTAssertTrue(item.waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["Check Off Frames"].exists)
    app.finishForm("Save")
    app.buttons["Edit Template"].tap()
    XCTAssertTrue(app.navigationBars["Edit Template"].waitForExistence(timeout: 10))
    app.putOnList("Sam's")
    app.finishForm("Assign")

    // What goes into it now is Sam's to do, and a template notifies nobody at once.
    app.startTask("Sweep the porch")
    app.flip("When it's done")
    XCTAssertFalse(app.switches["Right now"].exists)
    XCTAssertFalse(app.staticTexts["Notify Sam"].exists)
    try app.performHoneydoFormAudit()
    app.finishForm("Assign")
    XCTAssertTrue(app.task("Sweep the porch").waitForExistence(timeout: 10))
    XCTAssertEqual(app.task("Sweep the porch").text, "From you")
    app.closeProject("Spring cleaning")
    app.buttons["Complete \(kitchen)"].tap()
    XCTAssertTrue(
      app.task("Spring cleaning").waitForExistence(timeout: 10)
    )
  }
}

final class ScheduleLargestTextTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  func testEveryRowShows() throws {
    let app = XCUIApplication.honeydo(
      now: try XCTUnwrap(tuesdayNoon.date),
      textSize: .accessibilityExtraExtraExtraLarge
    )
    app.choose("Alex")
    app.addTask(bathroom)
    app.addTask(kitchen)
    app.edit(kitchen)
    app.repeatAfterDone()
    app.openSchedule()
    app.reveal(app.choice(bathroom))
    app.choice(bathroom).tap()
    XCTAssertTrue(app.navigationBars["Edit Task"].waitForExistence(timeout: 10))
    app.finishForm("Save")
    app.edit(bathroom)
    app.reveal(app.buttons["Comes Again"])
    app.buttons["Comes Again"].tap()
    XCTAssertTrue(app.navigationBars["Edit Template"].waitForExistence(timeout: 10))
    app.reveal(app.buttons["Starts 1 week after \(kitchen)"])
    app.finishForm("Cancel")
  }
}

extension XCUIApplication {
  // The row of a template in Upcoming.
  @MainActor
  func template(_ title: String) -> XCUIElement {
    buttons.matching(identifier: "task")
      .matching(NSPredicate(format: "label == %@ AND value CONTAINS 'Template'", title))
      .firstMatch
  }

  // The row of a task in the list to pick from.
  @MainActor
  fileprivate func choice(_ title: String) -> XCUIElement {
    buttons.matching(identifier: "choice")[title]
  }

  // Has the task of the form that is open repeat after it's done.
  @MainActor
  fileprivate func repeatAfterDone() {
    let choice = segmentedControls.buttons["After it's done"]
    reveal(choice)
    choice.tap()
    // The due date that this adds can push it off the screen.
    reveal(choice)
    XCTAssertTrue(choice.wait(for: \.isSelected, toEqual: true, timeout: 10))
  }

  // Opens the list to pick from.
  @MainActor
  fileprivate func openSchedule() {
    let row = buttons.matching(NSPredicate(format: "label BEGINSWITH 'Schedule'")).firstMatch
    reveal(row)
    row.tap()
    XCTAssertTrue(navigationBars["Schedule"].waitForExistence(timeout: 10))
  }

  // Has checking off what the form shows schedule another task, 3 days later.
  @MainActor
  func schedule(_ title: String) {
    repeatAfterDone()
    setInterval(3, "days")
    openSchedule()
    choice(title).tap()
    XCTAssertTrue(navigationBars["Schedule"].waitForNonExistence(timeout: 10))
  }
}
