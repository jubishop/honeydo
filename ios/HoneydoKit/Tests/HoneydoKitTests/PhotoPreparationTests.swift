import AppSync
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import HoneydoKit

struct PhotoPreparationTests {
  // The picture's thirds are red, green, and blue.
  @Test func keepsTheWholePicture() async throws {
    let photo = try await PhotoPreparation.photo(from: file(await picture(900, 300)))
    let image = try #require(await PhotoPreparation.preview(of: photo.jpeg, longSide: 1_600))
    #expect(image.width == 900)
    #expect(image.height == 300)
    #expect(try color(image, atX: 0.1) == "red")
    #expect(try color(image, atX: 0.5) == "green")
    #expect(try color(image, atX: 0.9) == "blue")
    #expect(photo.address == PhotoAddress.of(photo.jpeg))
  }

  @Test(arguments: [(2_400, 1_800), (1_800, 2_400), (6_000, 20)])
  func shrinksALargePictureInProportion(width: Int, height: Int) async throws {
    let photo = try await PhotoPreparation.photo(from: file(await picture(width, height)))
    let size = try size(of: photo.jpeg)
    #expect(max(size.width, size.height) == SyncLimits.photoEdge)
    let scale = Double(SyncLimits.photoEdge) / Double(max(width, height))
    #expect(abs(Double(size.width) - Double(width) * scale) <= 1)
    #expect(abs(Double(size.height) - Double(height) * scale) <= 1)
  }

  // Noise compresses badly.
  @Test func fitsTheServersLimits() async throws {
    let noise = try await picture(2_400, 2_000, noise: true)
    let photo = try await PhotoPreparation.photo(from: file(noise))
    #expect(photo.jpeg.count <= SyncLimits.photoBytes)
    let size = try size(of: photo.jpeg)
    #expect(size.width <= SyncLimits.photoEdge)
    #expect(abs(Double(size.width) / Double(size.height) - 1.2) < 0.01)
  }

  // A photo taken with the phone upright is stored sideways, with its orientation beside it.
  @Test func turnsAPictureUpright() async throws {
    let sideways = try file(await picture(900, 300), orientation: .right)
    let photo = try await PhotoPreparation.photo(from: sideways)
    let image = try #require(await PhotoPreparation.preview(of: photo.jpeg, longSide: 1_600))
    #expect(image.width == 300)
    #expect(image.height == 900)
    // Turned a quarter clockwise, its left third is at the top.
    #expect(try color(image, atX: 0.5, y: 0.1) == "red")
    #expect(try color(image, atX: 0.5, y: 0.9) == "blue")
  }

  @Test func dropsWhereThePictureWasTaken() async throws {
    let taken = try file(await picture(300, 300))
    #expect(try properties(of: taken)[kCGImagePropertyGPSDictionary] != nil)
    let photo = try await PhotoPreparation.photo(from: taken)
    #expect(try properties(of: photo.jpeg)[kCGImagePropertyGPSDictionary] == nil)
  }

  @Test func refusesWhatIsNotAPicture() async {
    await #expect(throws: PhotoPreparation.Failure.unreadable) {
      try await PhotoPreparation.photo(from: Data("not a picture".utf8))
    }
  }
}

// A picture whose left, middle, and right thirds are red, green, and blue, or noise.
@concurrent
private func picture(_ width: Int, _ height: Int, noise: Bool = false) async throws -> CGImage {
  var pixels = Data(capacity: width * height * 4)
  if noise {
    var random = SplitMix64(seed: 7)
    let pairs = (0..<(width * height + 1) / 2).map { _ in random.next() }
    pairs.withUnsafeBytes { unsafe pixels.append(contentsOf: $0.prefix(width * height * 4)) }
  } else {
    let row = (0..<width)
      .flatMap { column -> [UInt8] in
        let third = min(column * 3 / width, 2)
        return [0, 1, 2].map { $0 == third ? 230 : 20 } + [255]
      }
    for _ in 0..<height { pixels.append(contentsOf: row) }
  }
  let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
  let provider = try #require(CGDataProvider(data: pixels as CFData))
  let image = unsafe CGImage(
    width: width,
    height: height,
    bitsPerComponent: 8,
    bitsPerPixel: 32,
    bytesPerRow: width * 4,
    space: space,
    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
    provider: provider,
    decode: nil,
    shouldInterpolate: false,
    intent: .defaultIntent
  )
  return try #require(image)
}

// The picture as a file from the photo library, with where it was taken and how the camera was
// held, as an EXIF orientation.
private func file(
  _ image: CGImage,
  orientation: CGImagePropertyOrientation = .up
) throws -> Data {
  let data = NSMutableData()
  let destination = try #require(
    CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
  )
  let properties: [CFString: Any] = [
    kCGImagePropertyOrientation: orientation.rawValue,
    kCGImagePropertyGPSDictionary: [
      kCGImagePropertyGPSLatitude: 37.77, kCGImagePropertyGPSLatitudeRef: "N",
    ],
  ]
  CGImageDestinationAddImage(destination, image, properties as CFDictionary)
  try #require(CGImageDestinationFinalize(destination))
  return data as Data
}

private func properties(of jpeg: Data) throws -> [CFString: Any] {
  let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
  return CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
}

private func size(of jpeg: Data) throws -> (width: Int, height: Int) {
  let properties = try properties(of: jpeg)
  return (
    try #require(properties[kCGImagePropertyPixelWidth] as? Int),
    try #require(properties[kCGImagePropertyPixelHeight] as? Int)
  )
}

// The color of the image at a share of its width and height from its top left: "red", "green", or
// "blue", whichever is strongest.
private func color(_ image: CGImage, atX x: Double, y: Double = 0.5) throws -> String {
  let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
  let context = try #require(
    unsafe CGContext(
      data: nil,
      width: image.width,
      height: image.height,
      bitsPerComponent: 8,
      bytesPerRow: image.width * 4,
      space: space,
      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )
  )
  context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
  let drawn = try #require(context.makeImage()?.dataProvider?.data) as Data
  let column = min(Int(x * Double(image.width)), image.width - 1)
  let row = min(Int(y * Double(image.height)), image.height - 1)
  let start = (row * image.width + column) * 4
  let channels = Array(drawn[start..<start + 3])
  let strongest = try #require(channels.indices.max { channels[$0] < channels[$1] })
  return ["red", "green", "blue"][strongest]
}
