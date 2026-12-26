import AppSync
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// A photo ready to keep and upload: a JPEG within the server's limits, and its address.
public struct PreparedPhoto: Hashable, Sendable {
  let jpeg: Data
  let address: String

  init(jpeg: Data) {
    self.jpeg = jpeg
    address = PhotoAddress.of(jpeg)
  }
}

// Turns a picture from the camera or library into a task's photo, or a screenshot into one that
// feedback can carry: all of it, upright, at most 1,600 pixels on its long side, and encoded as a JPEG
// of at most 1 MiB, lowering the quality and size until it fits. The JPEG is drawn from the pixels alone, so the original's metadata, such as where
// it was taken, stays on the phone.
enum PhotoPreparation {
  enum Failure: Error, Equatable {
    case unreadable
    case unconvertible
    case tooLarge
  }

  static let attempts: [(longSide: Int, quality: Double)] = [
    (SyncLimits.photoEdge, 0.8), (SyncLimits.photoEdge, 0.6), (1_200, 0.6), (900, 0.5), (600, 0.5),
  ]

  // These run off the caller's actor, since decoding, encoding, and hashing take a moment.

  @concurrent
  static func photo(from picture: Data) async throws(Failure) -> PreparedPhoto {
    guard let image = decode(picture, longSide: SyncLimits.photoEdge) else { throw .unreadable }
    for attempt in attempts {
      guard let drawn = draw(image, longSide: attempt.longSide),
        let jpeg = encode(drawn, quality: attempt.quality)
      else { throw .unconvertible }
      if jpeg.count <= SyncLimits.photoBytes { return PreparedPhoto(jpeg: jpeg) }
    }
    throw .tooLarge
  }

  // A photo at most `longSide` pixels on its long side, for a view of that size.
  @concurrent
  static func preview(of jpeg: Data, longSide: Int) async -> CGImage? {
    decode(jpeg, longSide: longSide)
  }

  // A picture upright, as its orientation says, at most `longSide` pixels on its long side.
  private static func decode(_ picture: Data, longSide: Int) -> CGImage? {
    guard let source = CGImageSourceCreateWithData(picture as CFData, nil),
      CGImageSourceGetCount(source) > 0
    else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceThumbnailMaxPixelSize: longSide,
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
  }

  // The picture redrawn in sRGB, at most `longSide` pixels on its long side, on white where it is
  // see-through, which a JPEG can't be.
  private static func draw(_ image: CGImage, longSide: Int) -> CGImage? {
    let scale = min(1, Double(longSide) / Double(max(image.width, image.height)))
    let bounds = CGRect(
      x: 0,
      y: 0,
      width: max(1, (Double(image.width) * scale).rounded()),
      height: max(1, (Double(image.height) * scale).rounded())
    )
    guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
    let context = unsafe CGContext(
      data: nil,
      width: Int(bounds.width),
      height: Int(bounds.height),
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: space,
      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )
    guard let context else { return nil }
    context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
    context.fill(bounds)
    context.interpolationQuality = .high
    context.draw(image, in: bounds)
    return context.makeImage()
  }

  static func encode(_ image: CGImage, quality: Double) -> Data? {
    let data = NSMutableData()
    guard
      let destination = CGImageDestinationCreateWithData(
        data as CFMutableData,
        UTType.jpeg.identifier as CFString,
        1,
        nil
      )
    else { return nil }
    let properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    return CGImageDestinationFinalize(destination) ? data as Data : nil
  }
}
