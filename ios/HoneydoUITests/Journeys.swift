import XCTest

// Steps the UI tests share, on Honeydo Dev's own database in the Simulator.
extension XCUIApplication {
  // Launches Honeydo Dev, on an empty database unless `fresh` is false, against a fake server, at a
  // fixed time when `now` is given. From "sample-tasks", Sam has assigned Alex "Pick up the cake", due
  // a day from now, and has "Book the dentist", "Return the drill", which Alex completed, and "Plan the
  // garden", which starts in three days, on their own list. That one has a history, of a turn done five
  // days ago and one left unfinished three days before. The first two have the same photo. The drill's
  // note is a web address, an email address, and "Before noon", each on a line of its own.
  // From "sample-projects", Sam has assigned Alex the project "Open the cabin", due a day from now and
  // each week, and has the project "Beach trip" on their own list, with the task "Book the hotel". The
  // first has "Air out the rooms", which Sam completed, "Check the pipes", with one of its two items
  // checked off, and "Sweep the porch", and a history of a turn done six days ago and one left unfinished a
  // week before.
  // "showcase" is the household that ScreenshotTests shows.
  // Feedback goes nowhere. iOS asks nothing about notifications, which are "allowed" or "denied".
  // `tapped` is the ID of a task whose notification launches the app. `locked` launches it as before
  // the phone's first unlock after a restart. `textSize` launches it at that text size.
  @MainActor
  static func honeydo(
    fresh: Bool = true,
    now: Date? = nil,
    server: String = "accepting",
    notifications: String = "allowed",
    tapped: String? = nil,
    locked: Bool = false,
    textSize: UIContentSizeCategory? = nil
  ) -> XCUIApplication {
    let app = XCUIApplication()
    if let textSize {
      app.launchArguments = ["-UIPreferredContentSizeCategoryName", textSize.rawValue]
    }
    if fresh { app.launchEnvironment["HONEYDO_FRESH_DATA"] = "1" }
    app.launchEnvironment["HONEYDO_FAKE_SERVER"] = server
    if let now {
      app.launchEnvironment["HONEYDO_NOW"] = String(Int(now.timeIntervalSince1970 * 1000))
    }
    app.launchEnvironment["HONEYDO_NOTIFICATIONS"] = notifications
    app.launchEnvironment["HONEYDO_NOTIFICATION_TAP"] = tapped
    if locked { app.launchEnvironment["HONEYDO_LOCKED"] = "1" }
    app.launchEnvironment["HONEYDO_ANIMATIONS"] = "0"
    app.launch()
    return app
  }

  // Says at first launch who uses the phone, which opens their list.
  @MainActor
  func choose(_ person: String) {
    XCTAssertTrue(buttons[person].waitForExistence(timeout: 10))
    buttons[person].tap()
    XCTAssertTrue(listChoice("Mine").waitForExistence(timeout: 10))
  }

  // The title while "Mine" or the other person's list shows, which opens the menu of both.
  @MainActor
  func listChoice(_ name: String) -> XCUIElement { navigationBars.buttons[listTitle(name)] }

  // What the title and its menu call a list, which the form calls "Mine", "Sam's", or "Alex's".
  private func listTitle(_ name: String) -> String {
    switch name {
    case "Mine": "My List"
    case "Sam's": "Her List"
    case "Alex's": "His List"
    default: preconditionFailure("No list is called \(name)")
    }
  }

  // Switches to a list from the title's menu, which has a check on the one that shows.
  @MainActor
  func show(_ list: String) {
    let title = navigationBars.buttons.matching(NSPredicate(format: "label ENDSWITH ' List'"))
      .firstMatch
    let shown = title.label
    title.tap()
    let choice = collectionViews.buttons[listTitle(list)]
    XCTAssertTrue(choice.waitForExistence(timeout: 10))
    XCTAssertTrue(collectionViews.buttons[shown].isSelected)
    XCTAssertFalse(choice.isSelected)
    choice.tap()
    XCTAssertTrue(listChoice(list).waitForExistence(timeout: 10))
  }

  // A task's row, whose value reads when it is due or, until then, starts, who did it and who assigned
  // it, and whether it is private and has a photo, and which opens it.
  @MainActor
  func task(_ title: String) -> XCUIElement {
    buttons.matching(identifier: "task").matching(NSPredicate(format: "label == %@", title))
      .firstMatch
  }

  // The titles of the tasks on screen, from the top.
  @MainActor
  var taskTitles: [String] {
    buttons.matching(identifier: "task").allElementsBoundByIndex
      .sorted { $0.frame.minY < $1.frame.minY }
      .map(\.label)
  }

  // Waits for the list to show these tasks, in this order.
  @MainActor
  func waitForTasks(_ titles: [String], line: UInt = #line) {
    let shown = XCTNSPredicateExpectation(
      predicate: NSPredicate { app, _ in
        MainActor.assumeIsolated { (app as? XCUIApplication)?.taskTitles == titles }
      },
      object: self
    )
    _ = XCTWaiter().wait(for: [shown], timeout: 10)
    XCTAssertEqual(taskTitles, titles, line: line)
  }

  // The bar shown while sync can't keep up, whose text includes `text` when it is given.
  @MainActor
  func syncNotice(_ text: String? = nil) -> XCUIElement {
    let bars = descendants(matching: .any).matching(identifier: "Sync Notice")
    guard let text else { return bars.firstMatch }
    return bars.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
  }

  // Opens the form for a new task and types its title.
  @MainActor
  func startTask(_ title: String) {
    buttons["New Task"].tap()
    let field = textFields["Title"]
    XCTAssertTrue(field.waitForExistence(timeout: 10))
    XCTAssertTrue(keyboards.firstMatch.waitForExistence(timeout: 10))
    field.typeText(title)
  }

  // The form's note.
  @MainActor
  var note: XCUIElement { textViews["Note"] }

  // Taps a line of the note, the first being 0, at a point across its width.
  @MainActor
  func tapNote(line: Int, of lines: Int, across: CGFloat) {
    let down = (CGFloat(line) + 0.5) / CGFloat(lines)
    note.coordinate(withNormalizedOffset: CGVector(dx: across, dy: down)).tap()
  }

  // Taps the form's button that saves it, which closes the form.
  @MainActor
  func finishForm(_ button: String) {
    navigationBars.buttons[button].tap()
    XCTAssertTrue(textFields["Title"].waitForNonExistence(timeout: 10))
  }

  @MainActor
  func addTask(_ title: String, isPrivate: Bool = false) {
    startTask(title)
    if isPrivate { flip("Private") }
    finishForm("Add")
    XCTAssertTrue(task(title).waitForExistence(timeout: 10))
  }

  // Picks a task up with a long press, drags it to another's place, and lets go. On a busy Mac, iOS can
  // take most of a second to begin the drag, and drops a task where it was if the finger has stopped by
  // then, so it moves far slower than `.slow`, which passes a row in a fifth of a second.
  @MainActor
  func drag(_ title: String, onto other: String) {
    task(title)
      .press(
        forDuration: 1,
        thenDragTo: task(other),
        withVelocity: XCUIGestureVelocity(30),
        thenHoldForDuration: 0.5
      )
  }

  // Swipes a task's or project's row to delete it, or taps the button in the form that shows it, which asks
  // first.
  @MainActor
  func askToDelete(_ title: String, inForm: Bool = false, kind: String = "Task") {
    if inForm {
      reveal(buttons["Delete \(kind)"])
      buttons["Delete \(kind)"].tap()
    } else {
      task(title).swipeLeft()
      buttons["Delete"].tap()
    }
    XCTAssertTrue(deletionQuestion(title).waitForExistence(timeout: 10))
  }

  @MainActor
  func deletionQuestion(_ title: String) -> XCUIElement {
    alerts["Delete \u{201C}\(title)\u{201D}?"]
  }

  // Asks to go on to the next turn of a task or project without doing this one, in either of those ways.
  @MainActor
  func askToSkip(_ title: String, inForm: Bool = false) {
    if inForm { reveal(buttons["Skip"]) } else { task(title).swipeLeft() }
    buttons["Skip"].tap()
    XCTAssertTrue(skipQuestion(title).waitForExistence(timeout: 10))
  }

  @MainActor
  func skipQuestion(_ title: String) -> XCUIElement {
    alerts["Skip \u{201C}\(title)\u{201D}?"]
  }

  // Deletes a task or project, and says so when asked.
  @MainActor
  func delete(_ title: String, inForm: Bool = false, kind: String = "Task") {
    askToDelete(title, inForm: inForm, kind: kind)
    alerts.buttons["Delete \(kind)"].tap()
    XCTAssertTrue(deletionQuestion(title).waitForNonExistence(timeout: 10))
  }

  // A deleted task in the Recently Deleted group, whose value reads who deleted it and how long it can be
  // put back.
  @MainActor
  func deletedTask(_ title: String) -> XCUIElement {
    descendants(matching: .any).matching(identifier: "deleted task")
      .matching(NSPredicate(format: "label == %@", title))
      .firstMatch
  }

  // Opens a project's tasks from its row.
  @MainActor
  func openProject(_ title: String) {
    task(title).tap()
    XCTAssertTrue(navigationBars[title].waitForExistence(timeout: 10))
  }

  // Goes back from a project's tasks to the list that the project is on.
  @MainActor
  func closeProject(_ title: String) {
    navigationBars[title].buttons["BackButton"].tap()
    XCTAssertTrue(navigationBars[title].waitForNonExistence(timeout: 10))
  }

  // Opens the history of "Plan the garden", of the sample tasks.
  @MainActor
  func openHistoryOfTheGarden() {
    show("Sam's")
    buttons["Upcoming (1)"].tap()
    edit("Plan the garden")
    buttons["History, Done 1 time"].tap()
    XCTAssertTrue(navigationBars["Done 1 time"].waitForExistence(timeout: 10))
  }

  // An entry of a history that has items, by its day, whose value reads how many were checked off.
  @MainActor
  func historyEntry(_ day: String) -> XCUIElement {
    buttons.matching(NSPredicate(format: "label BEGINSWITH %@", day)).firstMatch
  }

  // Opens a task's form from its row.
  @MainActor
  func edit(_ title: String) {
    task(title).tap()
    XCTAssertTrue(navigationBars["Edit Task"].waitForExistence(timeout: 10))
  }

  // Puts the form's task on "Mine" or the other person's list.
  @MainActor
  func putOnList(_ name: String) {
    buttons.matching(NSPredicate(format: "label BEGINSWITH 'List'")).firstMatch.tap()
    let choice = collectionViews.buttons[name].firstMatch
    XCTAssertTrue(choice.waitForExistence(timeout: 10))
    choice.tap()
  }

  // Picks when the form's task starts: "Now", "On a Date", or "Someday".
  @MainActor
  func pickStart(_ choice: String) {
    let starts = buttons.matching(NSPredicate(format: "label BEGINSWITH 'Starts'")).firstMatch
    reveal(starts)
    starts.tap()
    let button = collectionViews.buttons[choice].firstMatch
    XCTAssertTrue(button.waitForExistence(timeout: 10))
    button.tap()
  }

  // Swipes a task's row right and taps the button that shows, "Move to Someday" or "Move to List". A swipe
  // across the whole row would press that itself.
  @MainActor
  func swipeRight(_ title: String, toTap button: String) {
    let start = task(title).coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
    start.press(
      forDuration: 0.05,
      thenDragTo: start.withOffset(CGVector(dx: 110, dy: 0)),
      withVelocity: .default,
      thenHoldForDuration: 0.1
    )
    XCTAssertTrue(buttons[button].waitForExistence(timeout: 10))
    buttons[button].tap()
    XCTAssertTrue(buttons[button].waitForNonExistence(timeout: 10))
  }

  // Scrolls something in the form up into view a little at a time, since the keyboard can cover much of
  // the form, and a swipe would pass the row. It drags beside the rows, where nothing else can be hit.
  @MainActor
  func reveal(_ element: XCUIElement) {
    let (start, end) = (CGVector(dx: 0.02, dy: 0.5), CGVector(dx: 0.02, dy: 0.35))
    for _ in 0..<12 {
      if isInReach(element) { return }
      coordinate(withNormalizedOffset: start)
        .press(
          forDuration: 0.05,
          thenDragTo: coordinate(withNormalizedOffset: end),
          withVelocity: .default,
          thenHoldForDuration: 0.1
        )
    }
    XCTAssertTrue(isInReach(element), element.description)
  }

  // Drags the form until the middle of something in it is at this height, since the audit misreads some
  // rows wherever they come last on screen. Each caller's height is well within a range that it reads
  // right.
  @MainActor
  func scroll(_ element: XCUIElement, to height: CGFloat) {
    var left = CGFloat.infinity
    for _ in 0..<12 {
      // One that is missing is below the screen.
      left = height - (element.exists ? element.frame.midY : 2 * frame.maxY)
      if abs(left) < 6 { return }
      let start = coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5))
      // The first 10 points of a drag scroll nothing.
      let distance = max(-250, min(250, left)) + (left < 0 ? -10 : 10)
      start.press(
        forDuration: 0.05,
        thenDragTo: start.withOffset(CGVector(dx: 0, dy: distance)),
        withVelocity: .slow,
        thenHoldForDuration: 0.3
      )
    }
    XCTFail("The form stopped \(left) points short.")
  }

  // Scrolls a list until its last row, which is missing until it is near the screen, moves no more.
  @MainActor
  func scrollToEnd(_ last: XCUIElement) {
    var bottom: CGFloat?
    for _ in 0..<20 {
      swipeUp()
      let reached = last.exists ? last.frame.maxY : nil
      if let reached, reached == bottom { return }
      bottom = reached
    }
    XCTFail("The list never stopped at its last row.")
  }

  // Whether something ends above the keyboard, or the bottom of the screen, and can be hit. It reads the
  // frame first, since asking XCTest whether it can hit a covered row takes a second or more, and on a
  // busy Mac can fail the test.
  @MainActor
  private func isInReach(_ element: XCUIElement) -> Bool {
    guard element.exists || element.waitForExistence(timeout: 1) else { return false }
    let shape = element.frame
    guard !shape.isEmpty, shape.maxY <= uncoveredBottom else { return false }
    return element.isHittable || element.wait(for: \.isHittable, toEqual: true, timeout: 1)
  }

  // The top of the keyboard, whose word suggestions sit above the frame of its keys, or without one,
  // the bottom of the screen. Once a test has typed with `typeKey`, as on a hardware keyboard, the
  // Simulator can keep the one on screen below it, for later tests too, with only its keys.
  @MainActor
  var uncoveredBottom: CGFloat {
    let keyboard = otherElements["inputView"]
    return keyboards.firstMatch.exists && keyboard.exists ? keyboard.frame.minY : frame.maxY
  }

  // One of the form's switches, in view.
  @MainActor
  func formSwitch(_ name: String) -> XCUIElement {
    reveal(switches[name])
    return switches[name]
  }

  // Flips one of the form's switches.
  @MainActor
  func flip(_ name: String) {
    let setting = formSwitch(name)
    let before = setting.text
    setting.switches.firstMatch.tap()
    XCTAssertTrue(setting.wait(for: \.text, toEqual: before == "1" ? "0" : "1", timeout: 10), name)
  }

  @MainActor
  func openSettings() {
    navigationBars.buttons["Settings"].tap()
    XCTAssertTrue(navigationBars["Settings"].waitForExistence(timeout: 10))
  }

  @MainActor
  func closeSettings() {
    navigationBars["Settings"].buttons["Close"].tap()
    XCTAssertTrue(navigationBars["Settings"].waitForNonExistence(timeout: 10))
  }
}

extension XCUIElement {
  @MainActor var text: String { (value as? String) ?? "" }

  // Replaces a text field's text, from a cursor at its end.
  @MainActor
  func replaceText(_ replacement: String) {
    coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
    let deletions = String(repeating: XCUIKeyboardKey.delete.rawValue, count: text.count)
    typeText(deletions + replacement)
  }
}
