import XCTest

final class VoiceOverTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  // Swiping up says each action of the row that VoiceOver is on. XCTest can't then choose one, so
  // HoneydoKit's tests cover what they do.
  @MainActor
  func testOffersARowsActionsOnTheOtherList() throws {
    let app = XCUIApplication.honeydo(server: "sample-tasks")
    app.choose("Alex")
    app.show("Sam's")
    app.buttons["Completed (1)"].tap()
    app.buttons["Put Back Return the drill"].tap()
    app.waitForTasks(["Return the drill", "Book the dentist"])

    let voiceOver = XCUIDevice.shared.voiceOverService
    addTeardownBlock { @MainActor in try voiceOver.disable() }
    try voiceOver.enable()
    var heard: [String] = []
    while heard.last?.hasPrefix("Book the dentist") != true, heard.count < 15 {
      heard.append(try voiceOver.moveForward().utterance)
    }
    XCTAssertTrue(heard.contains { $0.hasPrefix("Complete Book the dentist") }, "\(heard)")
    XCTAssertEqual(heard.last?.hasPrefix("Book the dentist"), true, "\(heard)")
    var actions: [String] = []
    while actions.last != "Move to Top", actions.count < 10 {
      app.swipeUp(velocity: .fast)
      actions.append(try voiceOver.currentSpeech().utterance)
    }
    XCTAssertEqual(Set(actions), ["Delete", "Move Up", "Move to Top"])
  }
}
