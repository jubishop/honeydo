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
    app.addItems(["Buy"])
    // The keyboard goes along with the item being typed in.
    app.dragItem("Buy", onto: "Measure the beds")
    app.typeText(" soil\n")
    // Return in an empty item ends typing.
    app.typeText("\n")
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))
    app.waitForItemFields(["Buy soil", "", "Measure the beds", "Order seeds"])
    app.dragItem("Order seeds", onto: "Measure the beds")
    app.waitForItemFields(["Buy soil", "", "Order seeds", "Measure the beds"])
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

  // iOS scrolls the form while an item is held close above the keyboard, which leaves nowhere to drop it.
  @MainActor
  func testDragsAnItemBelowTheOneBeingTypedIn() {
    let app = XCUIApplication.honeydo(server: "sample-tasks")
    app.choose("Alex")
    app.show("Sam's")
    app.buttons["Upcoming (1)"].tap()
    app.edit("Plan the garden")
    app.addItems(["Buy soil"])
    app.dragItem("Measure the beds", onto: "Buy soil")
    app.waitForItemFields(["Order seeds", "Buy soil", "Measure the beds"])
    app.dragItem("Measure the beds", onto: "Order seeds")
    app.waitForItemFields(["Measure the beds", "Order seeds", "Buy soil"])
    // The next item takes the place just above the keyboard.
    app.typeText("\nWater")
    app.waitForItemFields(["Measure the beds", "Order seeds", "Buy soil", "Water"])
    app.dragItem("Order seeds", onto: "Water")
    app.waitForItemFields(["Measure the beds", "Buy soil", "Water", "Order seeds"])
  }

  // The keyboard is in an item out of sight, which only a new item scrolls back to.
  @MainActor
  func testRemovingAnItemLeavesTheFormInPlace() {
    let app = XCUIApplication.honeydo()
    app.choose("Alex")
    app.startTask("Pack for the beach\n")
    app.addItems((1...16).map { "Thing \($0)" })
    app.waitUntilAboveTheKeyboard("Thing 16")
    for _ in 0..<4 where !app.itemField("Thing 1").isHittable { app.swipeDown() }
    app.itemField("Thing 1").swipeLeft()
    app.buttons["Remove"].tap()
    XCTAssertTrue(app.itemField("Thing 1").waitForNonExistence(timeout: 10))
    XCTAssertTrue(app.itemField("Thing 2").isHittable)
  }

  // Each line of the note leaves less room above the keyboard for the item, which takes three.
  @MainActor
  func testAnItemThatWrapsStaysAboveTheKeyboard() {
    let app = XCUIApplication.honeydo()
    app.choose("Alex")
    app.startTask("Pack for the beach")
    app.note.tap()
    app.typeText("One\nTwo\nThree\nFour\nFive")
    let item =
      "Sunscreen, the big bottle from the cabinet in the hall, and the small one for the car"
    app.addItems([item])
    app.waitUntilAboveTheKeyboard(item)
  }

  // On a smaller iPhone, scrolling to the end of an item this long, or to Add Item, would hide the cursor.
  @MainActor
  func testTypingAtTheStartOfALongItemKeepsItInSight() {
    let app = XCUIApplication.honeydo(textSize: .extraExtraExtraLarge)
    app.choose("Alex")
    app.startTask("Pack\n")
    let long = Array(repeating: "Sunscreen for the car", count: 8).joined(separator: ", ")
    app.addItems([long])
    for _ in 0..<4 where !app.textFields["Title"].isHittable { app.swipeDown() }
    app.textFields["Title"].tap()
    app.scroll(app.staticTexts["Checklist"], to: 320)
    let item = app.textFields["Item"]
    let top = item.frame.minY
    XCTAssertGreaterThan(item.frame.maxY, app.uncoveredBottom)
    item.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0))
      .withOffset(CGVector(dx: 0, dy: 20)).tap()
    app.typeText("s")
    app.waitForItemFields(["Sunscreens" + long.dropFirst("Sunscreen".count)])
    XCTAssertGreaterThan(item.frame.minY, top - 2)
  }

  @MainActor
  func testShowsAChecklistInTheLargestText() throws {
    let app = XCUIApplication.honeydo(
      server: "sample-tasks",
      textSize: .accessibilityExtraExtraExtraLarge
    )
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

final class ChecklistTypingTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  // Right after each Return, and far faster than by hand. The last items would be beneath the keyboard had
  // the form not scrolled.
  @MainActor
  func testKeepsEveryLetterTypedAfterReturn() {
    let app = XCUIApplication.honeydo()
    app.choose("Alex")
    app.startTask("Pack for the beach\n")
    let items = (1...12).map { "Thing number \($0)" }
    app.addItems(items)
    app.waitUntilAboveTheKeyboard("Thing number 12")
    app.finishForm("Add")
    let count = app.buttons["Checklist of Pack for the beach"]
    XCTAssertTrue(count.wait(for: \.text, toEqual: "0 of 12 done, collapsed", timeout: 10))
    count.tap()
    XCTAssertTrue(app.item("Thing number 1").waitForExistence(timeout: 10))
    XCTAssertEqual(app.items, items)
  }

  // Typing goes on before the rest of the item, and undoing it stops there, since the item above is done.
  @MainActor
  func testReturnInTheMiddleOfAnItemSplitsIt() {
    let app = XCUIApplication.honeydo()
    app.choose("Alex")
    app.startTask("Pack for the beach\n")
    app.addItems(["Passports Chargers"])
    app.typeKey(.leftArrow, modifierFlags: .option)
    app.typeText("\nBig ")
    app.waitForItemFields(["Passports ", "Big Chargers"])
    for _ in 0..<6 { app.typeKey("z", modifierFlags: .command) }
    app.waitForItemFields(["Passports ", "Chargers"])
  }

  // The cursor stays after what was pasted, whatever the item held before or after it.
  @MainActor
  func testTypingGoesOnAfterAPaste() {
    UIPasteboard.general.string = "Chargers\nTowels"
    let app = XCUIApplication.honeydo()
    app.choose("Alex")
    app.startTask("Pack for the beach\n")
    app.addItems(["Big hats"])
    app.typeKey(.leftArrow, modifierFlags: .option)
    app.typeKey("v", modifierFlags: .command)
    app.typeText("and ")
    app.waitForItemFields(["Big Chargers", "Towels and hats"])
    app.typeKey(.rightArrow, modifierFlags: .command)
    app.typeText("\n")
    app.typeKey("v", modifierFlags: .command)
    app.typeText("\nShirts")
    app.waitForItemFields(["Big Chargers", "Towels and hats", "Chargers", "Towels", "Shirts"])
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

  // Types items at the end of the form's checklist in one go, with Return between them.
  @MainActor
  fileprivate func addItems(_ items: [String]) {
    reveal(buttons["Add Item"])
    buttons["Add Item"].tap()
    typeText(items.joined(separator: "\n"))
  }

  // Waits until a form's item shows whole above the keyboard, since the form takes a moment to scroll.
  @MainActor
  fileprivate func waitUntilAboveTheKeyboard(_ item: String) {
    let above = XCTNSPredicateExpectation(
      predicate: NSPredicate { app, _ in
        MainActor.assumeIsolated {
          guard let app = app as? XCUIApplication else { return false }
          let field = app.itemField(item)
          return field.exists && field.frame.maxY <= app.uncoveredBottom
        }
      },
      object: self
    )
    XCTAssertEqual(XCTWaiter().wait(for: [above], timeout: 10), .completed)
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
