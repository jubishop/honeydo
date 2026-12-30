import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import Testing
import UniformTypeIdentifiers

@testable import HoneydoKit

@MainActor
struct FeedbackTests {
  @Test func sendsTheTrimmedMessageWithItsScreenshots() async throws {
    let sender = RecordingFeedbackSender()
    let model = FeedbackModel(sender: sender)
    #expect(!model.hasDraft)
    model.message = "\n The sort button is hard to find "
    let picture = SamplePicture.fromLibrary
    await model.attach([{ picture }, { SamplePicture.ofTask }])
    #expect(model.hasDraft)
    let jpegs = model.screenshots.map(\.jpeg)
    #expect(jpegs.count == 2)

    model.send()

    #expect(
      sender.sent == [Feedback(message: "The sort button is hard to find", screenshots: jpegs)]
    )
    #expect(model.phase == .sent)
    #expect(!model.hasDraft && !model.canSend)
  }

  @Test(arguments: ["", " \n "])
  func waitsForAMessage(_ message: String) {
    let sender = RecordingFeedbackSender()
    let model = FeedbackModel(sender: sender)
    model.message = message

    model.send()

    #expect(!model.canSend)
    #expect(sender.sent.isEmpty)
    #expect(model.phase == .composing)
  }

  @Test func aBuildWithNoSenderSendsNothing() {
    let model = FeedbackModel(sender: nil)
    model.message = "Hello"

    model.send()

    #expect(!model.isAvailable && !model.canSend)
    #expect(model.phase == .composing)
    #expect(model.message == "Hello")
  }

  // Sentry counts a message in Unicode code points: an emoji is one, and a decomposed é two.
  @Test func countsTheMessageAsSentryDoes() {
    let sender = RecordingFeedbackSender()
    let model = FeedbackModel(sender: sender)
    model.message = String(repeating: "a", count: 3_686) + "  "
    #expect(model.messageLength == .short)
    model.message = String(repeating: "a", count: 3_687)
    #expect(model.messageLength == .nearLimit(count: 3_687))
    model.message = "🍯" + String(repeating: "a", count: 4_093) + "e\u{301}\n"
    #expect(model.messageLength == .nearLimit(count: 4_096))
    #expect(model.canSend)

    let long = String(repeating: "a", count: 4_095) + "e\u{301}"
    model.message = long
    #expect(model.messageLength == .overLimit(count: 4_097))
    #expect(!model.canSend)
    model.send()
    #expect(sender.sent.isEmpty)
    #expect(model.message == long)
  }

  @Test func shrinksScreenshotsAndAttachesAtMostThree() async throws {
    let model = FeedbackModel(sender: nil)
    let screenshot = try await screenshot(1_206, 2_622)
    let load: @Sendable () async throws -> Data? = { screenshot }

    await model.attach([load, load, load, load])

    #expect(model.screenshots.count == 3)
    #expect(model.remainingScreenshots == 0)
    #expect(model.failure == nil)
    let first = try #require(model.screenshots.first)
    let jpeg = try #require(CGImageSourceCreateWithData(first.jpeg as CFData, nil))
    #expect(CGImageSourceGetType(jpeg) as String? == UTType.jpeg.identifier)
    #expect(CGImageSourceCreateImageAtIndex(jpeg, 0, nil)?.height == 1_600)
    #expect(first.thumbnail?.height == 512)

    model.remove(first.id)
    #expect(model.remainingScreenshots == 1)
  }

  @Test func saysWhenScreenshotsCannotBeAttached() async {
    let model = FeedbackModel(sender: nil)

    await model.attach([{ nil }, { throw CocoaError(.fileReadCorruptFile) }])
    #expect(model.failure == "2 screenshots couldn't be attached. Try others.")
    #expect(model.screenshots.isEmpty)

    model.failure = nil
    await model.attach([{ Data("not an image".utf8) }, { SamplePicture.ofTask }])
    #expect(model.failure == "A screenshot couldn't be attached. Try another.")
    #expect(model.screenshots.count == 1)
    #expect(model.phase == .composing)
  }
}

private final class RecordingFeedbackSender: FeedbackSender {
  private let reports = Mutex<[Feedback]>([])

  var sent: [Feedback] { reports.withLock { $0 } }

  func send(_ feedback: Feedback) {
    reports.withLock { $0.append(feedback) }
  }
}

// A screenshot as the photo library gives one, a PNG. Made off the main actor, since every other
// test there waits meanwhile, with its time limit running.
@concurrent
private func screenshot(_ width: Int, _ height: Int) async throws -> Data {
  let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
  let context = try #require(
    unsafe CGContext(
      data: nil,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: space,
      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )
  )
  context.setFillColor(CGColor(srgbRed: 1, green: 0.8, blue: 0.3, alpha: 1))
  context.fill(CGRect(x: 0, y: 0, width: width, height: height))
  let data = NSMutableData()
  let destination = try #require(
    CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
  )
  CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
  try #require(CGImageDestinationFinalize(destination))
  return data as Data
}
