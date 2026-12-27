import XCTest

// The library gives a picture twice as wide as it is tall, and Sam's sample task has a photo twice
// as tall as it is wide, so a photo's shape tells which it is, and that none is cropped.
final class PhotoTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  // A photo shows in the form as soon as it is picked, and stays with the task until it is removed.
  @MainActor
  func testAddsAndRemovesAPhoto() throws {
    let app = XCUIApplication.honeydo()
    app.choose("Alex")
    app.startTask("Fix the shelf")
    app.changePhoto("Add Photo", "Choose Photo")
    XCTAssertTrue(app.photo.waitForShape(2))
    app.finishForm("Add")
    XCTAssertTrue(app.task("Fix the shelf").wait(for: \.text, toEqual: "Has a photo", timeout: 10))
    try app.performHoneydoAudit()

    app.edit("Fix the shelf")
    XCTAssertTrue(app.photo.waitForShape(2))
    try app.performHoneydoAudit(pushedOff: [
      "Repeat", "Notify", "When it's due", "Add a due time to use this.", "At another time",
      "Private",
      "Sam can't see a private task.", "Delete Task",
    ])
    app.changePhoto("Change Photo", "Remove Photo")
    XCTAssertTrue(app.photo.waitForNonExistence(timeout: 10))
    app.finishForm("Save")
    XCTAssertTrue(app.task("Fix the shelf").wait(for: \.text, toEqual: "", timeout: 10))
  }

  // A photo from the other person's phone shows on one of their own tasks, full screen after a tap.
  @MainActor
  func testShowsTheOtherPersonsPhotoFullScreen() throws {
    let app = XCUIApplication.honeydo(server: "sample-tasks")
    app.choose("Alex")
    app.show("Sam's")
    XCTAssertTrue(
      app.task("Book the dentist").wait(for: \.text, toEqual: "Has a photo", timeout: 10)
    )
    app.task("Book the dentist").tap()
    XCTAssertTrue(app.photo.waitForShape(0.5))
    try app.performHoneydoAudit()

    app.photo.tap()
    let screen = app.navigationBars["Photo"]
    XCTAssertTrue(screen.waitForExistence(timeout: 10))
    let photo = app.images["Photo"]
    XCTAssertTrue(photo.waitForExistence(timeout: 10))
    XCTAssertEqual(photo.text, "Zoomed to 100 percent")
    try app.performHoneydoAudit()
    photo.pinch(withScale: 2, velocity: 2)
    XCTAssertNotEqual(photo.text, "Zoomed to 100 percent")
    screen.buttons["Close"].tap()
    XCTAssertTrue(screen.waitForNonExistence(timeout: 10))
    XCTAssertTrue(app.navigationBars["Sam's Task"].exists)
  }

  // Alex replaces the photo of a task that Sam assigned.
  @MainActor
  func testReplacesThePhotoOfAnAssignedTask() throws {
    let app = XCUIApplication.honeydo(server: "sample-tasks")
    app.choose("Alex")
    XCTAssertTrue(app.task("Pick up the cake").waitForExistence(timeout: 10))
    XCTAssertTrue(app.task("Pick up the cake").text.hasSuffix("Has a photo"))
    app.edit("Pick up the cake")
    XCTAssertTrue(app.photo.waitForShape(0.5))
    app.changePhoto("Change Photo", "Choose Photo")
    XCTAssertTrue(app.photo.waitForShape(2))
    app.finishForm("Save")
    app.edit("Pick up the cake")
    XCTAssertTrue(app.photo.waitForShape(2))
  }
}

extension XCUIApplication {
  // The photo in a task's form or reading sheet.
  @MainActor
  fileprivate var photo: XCUIElement { buttons["Photo"] }

  // Opens the form's photo menu and picks a choice in it.
  @MainActor
  fileprivate func changePhoto(_ menu: String, _ choice: String) {
    buttons[menu].tap()
    XCTAssertTrue(buttons[choice].waitForExistence(timeout: 10))
    buttons[choice].tap()
  }
}

extension XCUIElement {
  // Waits for the element to show a sample picture this many times as wide as it is tall.
  @MainActor
  fileprivate func waitForShape(_ shape: Double) -> Bool {
    let shown = XCTNSPredicateExpectation(
      predicate: NSPredicate { element, _ in
        MainActor.assumeIsolated {
          guard let element = element as? XCUIElement, element.exists,
            let shown = element.pictureShape
          else { return false }
          return abs(shown - shape) < 0.05
        }
      },
      object: self
    )
    return XCTWaiter().wait(for: [shown], timeout: 10) == .completed
  }

  // How many times as wide as it is tall the sample picture is that shows in the element's middle, by
  // its color, since the element takes in the plain rest of its row. Nil while none shows.
  @MainActor
  private var pictureShape: Double? {
    guard let image = screenshot().image.cgImage,
      let space = CGColorSpace(name: CGColorSpace.sRGB),
      let context = unsafe CGContext(
        data: nil,
        width: image.width,
        height: image.height,
        bitsPerComponent: 8,
        bytesPerRow: image.width * 4,
        space: space,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
      )
    else { return nil }
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    guard let drawn = context.makeImage()?.dataProvider?.data else { return nil }
    let bytes = [UInt8](drawn as Data)
    func isPicture(_ column: Int, _ row: Int) -> Bool {
      let pixel = bytes[((row * image.width + column) * 4)...].prefix(3)
      return Int(pixel.max() ?? 0) - Int(pixel.min() ?? 0) > 50
    }
    let width = (0..<image.width).count { isPicture($0, image.height / 2) }
    let height = (0..<image.height).count { isPicture(image.width / 2, $0) }
    return height > 0 ? Double(width) / Double(height) : nil
  }
}
