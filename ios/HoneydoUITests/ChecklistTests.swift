import XCTest

final class ChecklistTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  // Return starts the next item, and a check counts at once, on the list and in a form that closes without
  // saving. A drag takes an unfolded checklist along, and passes one whole.
  @MainActor
  func testWritesAChecklistAndChecksItOff() throws {
    let app = XCUIApplication.honeydo()
    app.choose("Alex")
    for title in ["Water the plants", "Wash the car"] { app.addTask(title) }
    app.startTask("Pack for the beach\n")
    app.addItems(["Passports", "Chargers", "Towels"])
    app.waitForItemFields(["Passports", "Chargers", "Towels"])
    app.finishForm("Add")

    let count = app.buttons["Checklist of Pack for the beach"]
    XCTAssertTrue(count.waitForExistence(timeout: 10))
    XCTAssertEqual(count.text, "0 of 3 done, collapsed")
    XCTAssertFalse(app.item("Passports").exists)
    count.tap()
    XCTAssertTrue(app.item("Passports").waitForExistence(timeout: 10))
    app.item("Passports").tap()
    XCTAssertTrue(app.item("Passports").wait(for: \.text, toEqual: "Checked", timeout: 10))
    XCTAssertEqual(app.item("Towels").text, "Not checked")
    XCTAssertEqual(count.text, "1 of 3 done, expanded")
    try app.performHoneydoAudit()

    app.edit("Pack for the beach")
    app.buttons["Check Off Chargers"].tap()
    XCTAssertTrue(app.buttons["Uncheck Chargers"].waitForExistence(timeout: 10))
    try app.performHoneydoAudit(pushedOff: [
      "Add Item", "Add Photo", "Start Date", "Due Date", "Repeat",
    ])
    app.navigationBars.buttons["Cancel"].tap()
    XCTAssertTrue(count.wait(for: \.text, toEqual: "2 of 3 done, expanded", timeout: 10))

    app.drag("Water the plants", onto: "Pack for the beach")
    app.waitForTasks(["Water the plants", "Pack for the beach", "Wash the car"])
    app.drag("Pack for the beach", onto: "Wash the car")
    app.waitForTasks(["Water the plants", "Wash the car", "Pack for the beach"])
    XCTAssertEqual(app.items, ["Passports", "Chargers", "Towels"])
  }
}

final class ChecklistFormTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  // On the other person's list, where what the form changes waits for its checkmark.
  @MainActor
  func testArrangesAndRemovesItems() {
    let app = XCUIApplication.honeydo(server: "sample-tasks")
    app.choose("Alex")
    app.show("Sam's")
    app.buttons["Upcoming (1)"].tap()
    app.edit("Plan the garden")
    app.addItems(["Buy soil", ""])
    // Return in an empty item ends typing.
    app.typeText("\n")
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))
    app.dragItem("Buy soil", onto: "Measure the beds")
    app.waitForItemFields(["Buy soil", "Measure the beds", "Order seeds", ""])
    app.itemField("Order seeds").swipeLeft()
    app.buttons["Remove"].tap()
    XCTAssertTrue(app.itemField("Order seeds").waitForNonExistence(timeout: 10))
    app.finishForm("Save")

    let count = app.buttons["Checklist of Plan the garden"]
    XCTAssertTrue(count.wait(for: \.text, toEqual: "1 of 2 done, collapsed", timeout: 10))
    count.tap()
    XCTAssertTrue(app.item("Buy soil").waitForExistence(timeout: 10))
    XCTAssertEqual(app.items, ["Buy soil", "Measure the beds"])
  }

  // Each line of the note leaves less room above the keyboard for the item, which takes three.
  @MainActor
  func testAnItemThatWrapsStaysAboveTheKeyboard() {
    let app = XCUIApplication.honeydo()
    app.choose("Alex")
    app.startTask("Pack for the beach")
    app.textFields["Note"].tap()
    app.typeText("One\nTwo\nThree\nFour\nFive")
    let item =
      "Sunscreen, the big bottle from the cabinet in the hall, and the small one for the car"
    app.addItems([item])
    let above = XCTNSPredicateExpectation(
      predicate: NSPredicate { app, _ in
        MainActor.assumeIsolated {
          guard let app = app as? XCUIApplication else { return false }
          return app.itemField(item).frame.maxY <= app.keyboards.firstMatch.frame.minY
        }
      },
      object: app
    )
    XCTAssertEqual(XCTWaiter().wait(for: [above], timeout: 10), .completed)
  }

  @MainActor
  func testShowsAChecklistInTheLargestText() throws {
    let app = XCUIApplication.honeydo(server: "sample-tasks", largestText: true)
    app.choose("Alex")
    app.show("Sam's")
    app.buttons["Upcoming (1)"].tap()
    app.swipeUp()
    app.buttons["Checklist of Plan the garden"].tap()
    app.swipeUp()
    XCTAssertTrue(app.item("Order seeds").isHittable)
    try app.performHoneydoAudit()
  }
}

extension XCUIApplication {
  // An item of an unfolded checklist, whose value reads whether it is checked off.
  @MainActor
  fileprivate func item(_ text: String) -> XCUIElement {
    buttons.matching(identifier: "checklist item")
      .matching(NSPredicate(format: "label == %@", text))
      .firstMatch
  }

  @MainActor
  fileprivate func itemField(_ text: String) -> XCUIElement {
    textFields.matching(NSPredicate(format: "value == %@", text)).firstMatch
  }

  // Types items at the end of the form's checklist, each after Return, whose new item takes a moment to have
  // the keyboard.
  @MainActor
  fileprivate func addItems(_ items: [String]) {
    reveal(buttons["Add Item"])
    buttons["Add Item"].tap()
    for (index, item) in items.enumerated() {
      if index > 0 { typeText("\n") }
      let typed = textFields.matching(
        NSPredicate(format: "label == 'Item' AND hasKeyboardFocus == true AND value == ''")
      )
      XCTAssertTrue(typed.firstMatch.waitForExistence(timeout: 10))
      typeText(item)
    }
  }

  // Drags one of the form's items by its handle, which VoiceOver and so XCTest pass over, to another's.
  @MainActor
  fileprivate func dragItem(_ text: String, onto other: String) {
    let handles = [text, other]
      .map {
        itemField($0).coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
          .withOffset(CGVector(dx: 30, dy: 0))
      }
    handles[0]
      .press(
        forDuration: 1,
        thenDragTo: handles[1],
        withVelocity: XCUIGestureVelocity(30),
        thenHoldForDuration: 0.5
      )
  }

  // The items on screen, from the top.
  @MainActor
  fileprivate var items: [String] {
    buttons.matching(identifier: "checklist item").allElementsBoundByIndex
      .sorted { $0.frame.minY < $1.frame.minY }
      .map(\.label)
  }

  // Waits for the form's items to have these texts, from the top, since a drop takes a moment to settle.
  @MainActor
  fileprivate func waitForItemFields(_ texts: [String], line: UInt = #line) {
    let shown = XCTNSPredicateExpectation(
      predicate: NSPredicate { app, _ in
        MainActor.assumeIsolated { (app as? XCUIApplication)?.itemFields == texts }
      },
      object: self
    )
    _ = XCTWaiter().wait(for: [shown], timeout: 10)
    XCTAssertEqual(itemFields, texts, line: line)
  }

  @MainActor
  private var itemFields: [String] {
    textFields.matching(NSPredicate(format: "label == 'Item'")).allElementsBoundByIndex
      .sorted { $0.frame.minY < $1.frame.minY }
      .map(\.text)
  }
}
