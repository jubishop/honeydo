import CoreGraphics
import Foundation

// Made-up pictures for UI tests of Honeydo Dev, which tell them apart by their shapes. They are dark,
// since the contrast audit takes a photo's color for the text of its row.
enum SamplePicture {
  // What the photo library gives: twice as wide as it is tall.
  static var fromLibrary: Data { picture(width: 800, height: 400, red: 0.1, green: 0.4, blue: 0.2) }

  // The photo of a sample task: twice as tall as it is wide.
  static var ofTask: Data { picture(width: 400, height: 800, red: 0.2, green: 0.4, blue: 0.7) }

  private static func picture(
    width: Int,
    height: Int,
    red: Double,
    green: Double,
    blue: Double
  ) -> Data {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
      let context = unsafe CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: space,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
      )
    else { fatalError("Couldn't draw a sample picture") }
    context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    guard let image = context.makeImage(),
      let jpeg = PhotoPreparation.encode(image, quality: 0.9)
    else { fatalError("Couldn't encode a sample picture") }
    return jpeg
  }
}
