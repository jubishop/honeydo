import CoreGraphics
import Foundation

// Made-up pictures for UI tests and screenshots of Honeydo Dev. The tests tell theirs apart by their shapes,
// and those are dark, since the contrast audit takes a photo's color for the text of its row.
enum SamplePicture {
  // What the photo library gives: twice as wide as it is tall.
  static var fromLibrary: Data { plain(width: 800, height: 400, red: 0.1, green: 0.4, blue: 0.2) }

  // The photo of a sample task: twice as tall as it is wide.
  static var ofTask: Data { plain(width: 400, height: 800, red: 0.2, green: 0.4, blue: 0.7) }

  // The photo of a showcase task: three colors of paint, brushed on a wall to choose from.
  static var ofPaint: Data {
    picture(width: 1_200, height: 800) { context in
      context.setFillColor(CGColor(srgbRed: 0.93, green: 0.91, blue: 0.87, alpha: 1))
      context.fill(CGRect(x: 0, y: 0, width: 1_200, height: 800))
      context.setLineCap(.round)
      context.setLineWidth(120)
      let paints = [(0.95, 0.80, 0.52), (0.85, 0.60, 0.24), (0.60, 0.37, 0.14)]
      for (index, (red, green, blue)) in paints.enumerated() {
        let left = 190 + Double(index) * 340
        // Each stroke's ends, and how dark its paint is, differ a little from the last one's.
        for stroke in 0..<11 {
          let (start, end) = (Double(stroke * 37 % 13), Double(stroke * 53 % 17))
          let shade = 1 - Double(stroke * 29 % 7) / 120
          context.setStrokeColor(
            CGColor(srgbRed: red * shade, green: green * shade, blue: blue * shade, alpha: 1)
          )
          let height = 170 + Double(stroke) * 46
          context.move(to: CGPoint(x: left + start, y: height))
          context.addLine(to: CGPoint(x: left + 150 - end, y: height + 6))
          context.strokePath()
        }
      }
    }
  }

  private static func plain(
    width: Int,
    height: Int,
    red: Double,
    green: Double,
    blue: Double
  ) -> Data {
    picture(width: width, height: height) { context in
      context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
      context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    }
  }

  private static func picture(width: Int, height: Int, draw: (CGContext) -> Void) -> Data {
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
    draw(context)
    guard let image = context.makeImage(),
      let jpeg = PhotoPreparation.encode(image, quality: 0.9)
    else { fatalError("Couldn't encode a sample picture") }
    return jpeg
  }
}
