import XCTest

final class VoiceOverTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
    // The first of these to run in a Simulator can wait minutes for VoiceOver, as `firstMove` says, and
    // then for each of its double taps to land and for a row's actions.
    executionTimeAllowance = 45 * 60
  }

  // XCTest can't choose one of a row's actions, so HoneydoKit's tests cover what they do.
  @MainActor
  func testOffersARowsActionsOnTheOtherList() throws {
    let app = XCUIApplication.honeydo(server: "sample-tasks")
    app.choose("Alex")
    app.show("Sam's")
    app.buttons["Completed (1)"].tap()
    app.buttons["Put Back Return the drill"].tap()
    app.waitForTasks(["Return the drill", "Book the dentist"])

    let voiceOver = try startVoiceOver()
    let heard = try voiceOver.moveForward(to: "Book the dentist")
    XCTAssertTrue(heard.contains { $0.hasPrefix("Complete Book the dentist") }, "\(heard)")
    try voiceOver.expectActions(
      ["Delete", "Move to Someday", "Move Up", "Move to Top"],
      of: "Book the dentist",
      in: app
    )
  }

  // A task in Someday offers what a swipe and a drag do there.
  @MainActor
  func testOffersTheActionsOfATaskInSomeday() throws {
    let app = XCUIApplication.honeydo()
    app.choose("Alex")
    for title in ["Build a treehouse", "Sort the old photos"] {
      app.addTask(title)
      app.swipeRight(title, toTap: "Move to Someday")
    }
    app.buttons["Someday (2)"].tap()
    app.waitForTasks(["Sort the old photos", "Build a treehouse"])

    let voiceOver = try startVoiceOver()
    let heard = try voiceOver.moveForward(to: "Build a treehouse")
    XCTAssertTrue(heard.contains { $0.contains("Someday (2)") }, "\(heard)")
    try voiceOver.expectActions(
      ["Delete", "Move to List", "Move Up", "Move to Top"],
      of: "Build a treehouse",
      in: app
    )
  }

  // A deleted task's row offers to put it back, as its arrow does, and to permanently delete it.
  @MainActor
  func testOffersToPutADeletedTaskBackOrDeleteIt() throws {
    let app = XCUIApplication.honeydo(server: "sample-tasks")
    app.choose("Alex")
    app.show("Sam's")
    app.delete("Book the dentist")
    app.buttons["Recently Deleted (1)"].tap()
    XCTAssertTrue(app.deletedTask("Book the dentist").waitForExistence(timeout: 10))

    let voiceOver = try startVoiceOver()
    let heard = try voiceOver.moveForward(to: "Book the dentist")
    XCTAssertTrue(heard.contains { $0.hasPrefix("Put Back Book the dentist") }, "\(heard)")
    XCTAssertEqual(heard.last?.contains("Deleted by you, 30 days left"), true, "\(heard)")
    try voiceOver.expectActions(["Delete", "Put Back"], of: "Book the dentist", in: app)
  }

  // Double taps unfold the items and check one off, as each then says, and the form's items offer to move
  // and to go.
  @MainActor
  func testReadsAndArrangesAChecklist() throws {
    let app = XCUIApplication.honeydo(server: "sample-tasks")
    app.choose("Alex")
    app.show("Sam's")
    app.buttons["Upcoming (1)"].tap()
    XCTAssertTrue(app.task("Plan the garden").waitForExistence(timeout: 10))

    let voiceOver = try startVoiceOver()
    let count = app.buttons["Checklist of Plan the garden"]
    var heard = try voiceOver.moveForward(to: count.label)
    XCTAssertEqual(heard.last?.contains("1 of 2 done, collapsed"), true, "\(heard)")
    count.doubleTap(until: count, \.text, is: "1 of 2 done, expanded")
    heard = try voiceOver.moveForward(to: "Order seeds")
    XCTAssertTrue(heard.contains { $0.contains("Measure the beds Checked") }, "\(heard)")
    XCTAssertEqual(heard.last?.hasPrefix("Order seeds Not checked"), true, "\(heard)")
    app.buttons["Order seeds"].doubleTap(until: count, \.text, is: "2 of 2 done, expanded")

    let item = app.buttons["Uncheck Order seeds"]
    try app.task("Plan the garden")
      .doubleTap(until: item, \.exists, is: true) {
        // One that presses twice opens the form and then, from there, the history.
        try voiceOver.tapWhileOff(app.navigationBars["Done 1 time"].buttons["BackButton"])
      }
    heard = try voiceOver.moveForward(to: "Item Order seeds")
    XCTAssertTrue(heard.contains { $0.contains("Uncheck Order seeds") }, "\(heard)")
    try voiceOver.expectActions(
      ["Remove", "Move Up", "Move to Top"],
      of: "Item Order seeds",
      in: app
    )
  }

  // A repeating project's row offers what a swipe does. A double tap opens it, and its tasks offer what a
  // swipe and a drag do.
  @MainActor
  func testOpensAProjectAndOffersItsTasksActions() throws {
    let app = XCUIApplication.honeydo(server: "sample-projects")
    app.choose("Alex")
    XCTAssertTrue(app.task("Open the cabin").waitForExistence(timeout: 10))

    let voiceOver = try startVoiceOver()
    var heard = try voiceOver.moveForward(to: "Open the cabin")
    XCTAssertEqual(heard.last?.contains("Project, 1 of 3 done"), true, "\(heard)")
    try voiceOver.expectActions(["Skip", "Delete"], of: "Open the cabin", in: app)
    let edit = app.buttons["Edit Project"]
    try app.task("Open the cabin")
      .doubleTap(until: edit, \.isHittable, is: true) {
        // One that presses twice opens the project and then its form, over this button.
        try voiceOver.tapWhileOff(app.navigationBars["Edit Project"].buttons["Cancel"])
      }
    heard = try voiceOver.moveForward(to: "Sweep the porch")
    XCTAssertTrue(heard.contains { $0.contains("Put Back Air out the rooms") }, "\(heard)")
    try voiceOver.expectActions(
      ["Delete", "Move Up", "Move to Top"],
      of: "Sweep the porch",
      in: app
    )
  }

  // A template's row says what it is and what it comes after, not that it can be checked off, and opens.
  @MainActor
  func testReadsAndOpensATemplate() throws {
    let app = XCUIApplication.honeydo()
    app.choose("Alex")
    for title in ["Mop the floor", "Clean the kitchen"] { app.addTask(title) }
    app.edit("Clean the kitchen")
    app.schedule("Mop the floor")
    app.finishForm("Save")
    app.delete("Mop the floor")
    app.buttons["Upcoming (1)"].tap()
    let template = app.template("Mop the floor")
    XCTAssertTrue(template.waitForExistence(timeout: 10))

    let voiceOver = try startVoiceOver()
    let heard = try voiceOver.moveForward(to: "Mop the floor")
    let words = "3 days after Clean the kitchen, Template"
    XCTAssertEqual(heard.last?.contains(words), true, "\(heard)")
    XCTAssertFalse(heard.contains { $0.hasPrefix("Complete Mop the floor") }, "\(heard)")
    template.doubleTap(until: app.navigationBars["Edit Template"], \.exists, is: true)
  }

  // The title says which list shows and that it opens a menu, where a double tap switches lists.
  @MainActor
  func testSwitchesListsFromTheTitle() throws {
    let app = XCUIApplication.honeydo(server: "sample-tasks")
    app.choose("Alex")

    let voiceOver = try startVoiceOver()
    let heard = try voiceOver.moveForward(to: "My List")
    XCTAssertEqual(heard.last?.contains("Pop up button"), true, "\(heard)")
    let other = app.collectionViews.buttons["Her List"]
    app.listChoice("Mine").doubleTap(until: other, \.exists, is: true)
    _ = try voiceOver.moveForward(to: "Her List")
    other.doubleTap(until: app.listChoice("Sam's"), \.exists, is: true)
    app.waitForTasks(["Book the dentist"])
  }

  // A double tap edits the note, though VoiceOver taps its start, where a web address is. A hosted test
  // covers its actions, since a swipe to hear them can open a menu that it begins on in the form.
  @MainActor
  func testEditsANoteThatOffersItsLinks() throws {
    let app = XCUIApplication.honeydo(server: "sample-tasks")
    app.choose("Alex")
    app.show("Sam's")
    app.buttons["Completed (1)"].tap()
    app.edit("Return the drill")

    let voiceOver = try startVoiceOver()
    let heard = try voiceOver.moveForward(to: "Note")
    XCTAssertEqual(heard.last?.contains("Before noon"), true, "\(heard)")
    XCTAssertEqual(heard.last?.contains("Actions available"), true, "\(heard)")
    // In about one launch of ten, no double tap on a text field does anything, SwiftUI's own included,
    // until VoiceOver starts again, sometimes twice.
    try app.note.doubleTap(until: app.keyboards.firstMatch, \.exists, is: true) {
      try voiceOver.startAgain(at: "Note")
    }
    XCTAssertEqual(app.state, .runningForeground)
  }

  @MainActor
  func testReadsAndUnfoldsTheHistory() throws {
    let app = XCUIApplication.honeydo(server: "sample-tasks")
    app.choose("Alex")
    app.openHistoryOfTheGarden()
    let missed = app.buttons.matching(NSPredicate(format: "value CONTAINS 'not finished'"))
      .firstMatch
    XCTAssertTrue(missed.waitForExistence(timeout: 10))

    let voiceOver = try startVoiceOver()
    var heard = try voiceOver.moveForward(to: missed.label)
    XCTAssertTrue(heard.contains { $0.contains("2 of 3 done, collapsed") }, "\(heard)")
    XCTAssertEqual(
      heard.last?.contains("1 of 2 done, not finished, collapsed"),
      true,
      "\(heard)"
    )
    missed.doubleTap(until: missed, \.text, is: "1 of 2 done, not finished, expanded")
    heard = try voiceOver.moveForward(to: "Weed")
    XCTAssertTrue(heard.contains { $0.contains("Measure the beds Not checked") }, "\(heard)")
    XCTAssertEqual(heard.last?.contains("Weed Checked"), true, "\(heard)")
  }

  @MainActor
  private func startVoiceOver() throws -> XCUIVoiceOverService {
    let voiceOver = XCUIDevice.shared.voiceOverService
    addTeardownBlock { @MainActor in try voiceOver.disable() }
    try voiceOver.enable()
    return voiceOver
  }
}

extension XCUIElement {
  // Double taps this for VoiceOver until another element's property reads as it then should, doing what
  // `recover` does after each that changed nothing. When VoiceOver is slow to answer a touch, the app gets
  // the first tap's raw touch too, so a button passes over VoiceOver's press, and then the raw touch is
  // cancelled. A Simulator can lose most double taps that way for minutes on end. Nothing tells of it but
  // what didn't change, and one that lands shows within two seconds. Both touches can press too, and when
  // the second opens something over what the first did, `recover` has to close it.
  // From jubishop/project-starter#304 on, `bin/check-ios` knows both failures by their first words, and
  // runs the test once more on another Simulator.
  @MainActor
  fileprivate func doubleTap<Value: Equatable>(
    until other: XCUIElement,
    _ property: KeyPath<XCUIElement, Value>,
    is value: Value,
    line: UInt = #line,
    recover: (() throws -> Void)? = nil
  ) rethrows {
    let deadline = Date.now + 6 * 60
    while true {
      doubleTap()
      if other.wait(for: property, toEqual: value, timeout: 5) { return }
      try recover?()
      guard isHittable else {
        // What this opens covers it too, and a busy Mac can take a while to show the rest.
        if other.wait(for: property, toEqual: value, timeout: 10) { return }
        return XCTFail("VoiceOver failed to double tap: something covers the element.", line: line)
      }
      guard Date.now < deadline else {
        return XCTFail("VoiceOver failed to double tap: nothing changed in 6 minutes.", line: line)
      }
    }
  }
}

extension XCUIVoiceOverService {
  // The first move once VoiceOver is on. In a Simulator that booted lately, VoiceOver can't start until
  // the voice service has, in the background, which took nine minutes on a busy Mac. Nothing tells of
  // it, and each move fails after some seconds without moving. Starting VoiceOver again doesn't help.
  @MainActor
  private func firstMove() throws -> String {
    let deadline = Date.now + 15 * 60
    while true {
      do {
        return try moveForward().utterance
      } catch {
        guard Date.now < deadline else { throw error }
      }
    }
  }

  // Moves to the element whose speech begins with a title, and returns what was heard on the way.
  @MainActor
  fileprivate func moveForward(to title: String) throws -> [String] {
    var heard = [try firstMove()]
    while heard.last?.hasPrefix(title) != true, heard.count < 15 {
      heard.append(try moveForward().utterance)
    }
    XCTAssertEqual(heard.last?.hasPrefix(title), true, "\(heard)")
    return heard
  }

  // Taps a button, if it is there, with VoiceOver off, since a plain tap only moves VoiceOver.
  @MainActor
  fileprivate func tapWhileOff(_ button: XCUIElement) throws {
    guard button.exists else { return }
    try disable()
    button.tap()
    try enable()
  }

  @MainActor
  fileprivate func startAgain(at title: String) throws {
    try disable()
    try enable()
    _ = try moveForward(to: title)
  }

  // Swipes up through the actions of the row that VoiceOver is on, whose speech begins with a title, until
  // the last of these. When VoiceOver is slow to answer a swipe, it can follow the finger to another row
  // instead, so this goes back and hears them again until they are right, for 6 minutes.
  @MainActor
  fileprivate func expectActions(
    _ actions: [String],
    of title: String,
    in app: XCUIApplication,
    line: UInt = #line
  ) throws {
    let deadline = Date.now + 6 * 60
    while true {
      var heard: [String] = []
      while heard.last != actions.last, heard.allSatisfy(actions.contains), heard.count < 10 {
        app.swipeUp(velocity: .fast)
        heard.append(try currentSpeech().utterance)
      }
      if Set(heard) == Set(actions) { return }
      guard Date.now < deadline else {
        return XCTFail(
          "The actions of \(title) were heard as \(heard), not \(actions).",
          line: line
        )
      }
      try startAgain(at: title)
    }
  }
}
