import XCTest

// Projects, whose tasks are on a screen of their own.
final class ProjectTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  // From the switch in the form to its last task, and back on the list.
  @MainActor
  func testAddsAProjectAndDoesItsTasks() throws {
    let app = XCUIApplication.honeydo()
    app.choose("Alex")
    app.addTask("Water the plants")
    app.startTask("Paint the hall")
    XCTAssertTrue(app.buttons["Add Item"].exists)
    app.buttons["Project"].tap()
    XCTAssertTrue(app.navigationBars["New Project"].waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["Add Item"].exists)
    app.finishForm("Add")
    app.waitForTasks(["Paint the hall", "Water the plants"])
    XCTAssertEqual(app.task("Paint the hall").text, "Project")

    app.openProject("Paint the hall")
    XCTAssertTrue(app.staticTexts["No tasks yet"].exists)
    for title in ["Tape the trim", "Buy paint", "Move the shelf"] { app.addTask(title) }
    app.waitForTasks(["Tape the trim", "Buy paint", "Move the shelf"])
    app.drag("Tape the trim", onto: "Buy paint")
    app.waitForTasks(["Buy paint", "Tape the trim", "Move the shelf"])
    app.buttons["Complete Buy paint"].tap()
    XCTAssertTrue(app.buttons["Put Back Buy paint"].waitForExistence(timeout: 10))
    app.waitForTasks(["Buy paint", "Tape the trim", "Move the shelf"])
    try app.performHoneydoAudit()

    app.closeProject("Paint the hall")
    XCTAssertEqual(app.task("Paint the hall").text, "Project, 1 of 3 done")
    try app.performHoneydoAudit()
    app.drag("Water the plants", onto: "Paint the hall")
    app.waitForTasks(["Water the plants", "Paint the hall"])
    app.buttons["Complete Paint the hall"].tap()
    app.buttons["Completed (1)"].tap()
    app.openProject("Paint the hall")
    app.waitForTasks(["Buy paint", "Tape the trim", "Move the shelf"])
    XCTAssertFalse(app.buttons["New Task"].isEnabled)
  }

  // Into the other person's project and out of it, and between the lists along with it.
  @MainActor
  func testMovesTasksAndProjects() throws {
    let app = XCUIApplication.honeydo(server: "sample-projects")
    app.choose("Alex")
    app.addTask("Rent a car", isPrivate: true)
    app.edit("Rent a car")
    XCTAssertTrue(app.switches["Due Date"].exists)
    app.putOnList("Beach trip")
    XCTAssertTrue(app.switches["Due Date"].waitForNonExistence(timeout: 10))
    let warning = "Sam can see this project, so they will see this task too."
    XCTAssertTrue(app.staticTexts[warning].exists)
    XCTAssertTrue(app.switches["When it's done"].exists)
    try app.performHoneydoAudit(pushedOff: [
      warning, "Checklist", "Add Item", "Add Photo", "Notify Sam", "Right now", "Notify Me",
      "When it's done", "Delete Task",
    ])
    app.finishForm("Assign")
    app.waitForTasks(["Open the cabin"])

    app.show("Sam's")
    app.openProject("Beach trip")
    app.waitForTasks(["Book the hotel", "Rent a car"])
    XCTAssertEqual(app.task("Rent a car").text, "From you")
    app.edit("Book the hotel")
    app.putOnList("Mine")
    XCTAssertTrue(app.switches["Due Date"].waitForExistence(timeout: 10))
    app.finishForm("Save")
    app.waitForTasks(["Rent a car"])

    app.buttons["Edit Project"].tap()
    XCTAssertTrue(app.navigationBars["Edit Project"].waitForExistence(timeout: 10))
    app.putOnList("Mine")
    app.finishForm("Save")
    app.closeProject("Beach trip")
    XCTAssertTrue(app.staticTexts["No Tasks"].waitForExistence(timeout: 10))
    app.show("Mine")
    app.waitForTasks(["Beach trip", "Book the hotel", "Open the cabin"])
    app.openProject("Beach trip")
    app.waitForTasks(["Rent a car"])
  }

  // One task goes back into its project, and a project takes its tasks along.
  @MainActor
  func testDeletesAndPutsBack() throws {
    let app = XCUIApplication.honeydo(server: "sample-projects")
    app.choose("Alex")
    app.show("Sam's")
    app.openProject("Beach trip")
    app.startTask("Pack towels")
    app.finishForm("Assign")
    app.waitForTasks(["Book the hotel", "Pack towels"])
    app.delete("Book the hotel")
    app.waitForTasks(["Pack towels"])
    app.closeProject("Beach trip")
    app.buttons["Recently Deleted (1)"].tap()
    XCTAssertTrue(app.deletedTask("Book the hotel").waitForExistence(timeout: 10))
    XCTAssertEqual(
      app.deletedTask("Book the hotel").text,
      "In Beach trip, Deleted by you, 30 days left"
    )
    try app.performHoneydoAudit()
    app.buttons["Put Back Book the hotel"].tap()
    let trip = app.task("Beach trip")
    XCTAssertTrue(trip.wait(for: \.text, toEqual: "Project, 0 of 2 done", timeout: 10))

    app.askToDelete("Beach trip")
    let message = "Its 2 tasks go with it. Either of you can put them all back for 30 days."
    XCTAssertTrue(app.staticTexts[message].exists)
    app.alerts.buttons["Delete Project"].tap()
    XCTAssertTrue(app.buttons["Recently Deleted (1)"].waitForExistence(timeout: 10))
    app.buttons["Put Back Beach trip"].tap()
    app.waitForTasks(["Beach trip"])
    app.openProject("Beach trip")
    app.waitForTasks(["Book the hotel", "Pack towels"])
    app.buttons["Edit Project"].tap()
    app.delete("Beach trip", inForm: true, kind: "Project")
    XCTAssertTrue(app.navigationBars["Beach trip"].waitForNonExistence(timeout: 10))
    XCTAssertTrue(app.buttons["Recently Deleted (1)"].waitForExistence(timeout: 10))
  }
}

final class RepeatingProjectTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  // Checking it off starts the next turn with nothing done, and its history has each turn's tasks with their
  // items beneath. Skipping one goes on to the turn after it.
  @MainActor
  func testStartsAgainAndKeepsItsHistory() throws {
    let app = XCUIApplication.honeydo(
      now: DateComponents(calendar: .current, year: 2026, month: 12, day: 22, hour: 12).date,
      server: "sample-projects"
    )
    app.choose("Alex")
    let cabin = app.task("Open the cabin")
    XCTAssertTrue(cabin.waitForExistence(timeout: 10))
    XCTAssertEqual(cabin.text, "Due Tomorrow, Repeats, From Sam, Project, 1 of 3 done")
    app.buttons["Complete Open the cabin"].tap()
    XCTAssertTrue(
      cabin.wait(
        for: \.text,
        toEqual: "Due Wed, Dec 30, Repeats, From Sam, Project, 0 of 3 done",
        timeout: 10
      )
    )
    app.openProject("Open the cabin")
    XCTAssertEqual(app.buttons["Checklist of Check the pipes"].text, "0 of 2 done, collapsed")
    XCTAssertEqual(app.buttons["Edit Project"].text, "Due Wed, Dec 30, Repeats, From Sam")
    app.buttons["Edit Project"].tap()
    XCTAssertTrue(app.buttons["History, Done 2 times"].waitForExistence(timeout: 10))
    app.buttons["History, Done 2 times"].tap()
    XCTAssertTrue(app.navigationBars["Done 2 times"].waitForExistence(timeout: 10))
    let missed = app.historyEntry("Dec 9, 2026")
    XCTAssertEqual(app.historyEntry("Dec 22, 2026").text, "1 of 3 done, collapsed")
    XCTAssertEqual(missed.text, "1 of 2 done, not finished, collapsed")
    missed.tap()
    for (item, value) in [
      ("Air out the rooms", "Checked"), ("Check the pipes", "Not checked"), ("Kitchen", "Checked"),
      ("Bathroom", "Not checked"),
    ] {
      // The project's own rows are still beneath the form.
      let row = app.otherElements
        .matching(NSPredicate(format: "label == %@ AND value == %@", item, value))
        .firstMatch
      XCTAssertTrue(row.waitForExistence(timeout: 10), item)
    }
    try app.performHoneydoAudit()
    app.navigationBars["Done 2 times"].buttons["BackButton"].tap()
    XCTAssertTrue(app.navigationBars["Edit Project"].waitForExistence(timeout: 10))
    app.askToSkip("Open the cabin", inForm: true)
    app.alerts.buttons["Skip"].tap()
    XCTAssertTrue(
      app.buttons["Edit Project"]
        .wait(for: \.text, toEqual: "Due Jan 6, 2027, Repeats, From Sam", timeout: 10)
    )
  }

  // The form picks from rows here, since it has no menus at this size.
  @MainActor
  func testShowsAProjectInTheLargestText() throws {
    let app = XCUIApplication.honeydo(
      server: "sample-projects",
      textSize: .accessibilityExtraExtraExtraLarge
    )
    app.choose("Alex")
    app.show("Sam's")
    XCTAssertTrue(app.task("Beach trip").waitForExistence(timeout: 10))
    try app.performHoneydoAudit()
    app.openProject("Beach trip")
    try app.performHoneydoAudit()
    app.edit("Book the hotel")
    let cabin = app.buttons["Open the cabin"]
    app.reveal(cabin)
    cabin.tap()
    app.finishForm("Save")
    XCTAssertTrue(app.staticTexts["No tasks yet"].waitForExistence(timeout: 10))
  }
}
