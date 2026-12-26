// Draws the app icons into Honeydo/Assets.xcassets: a white honeycomb cell
// whose outline runs on into a checkmark, on a honey color for Honeydo, and on
// the app's lighter dark-mode accent for Honeydo Dev. Each is one opaque
// 1024-pixel PNG, since App Store Connect rejects an icon with an alpha
// channel, and iOS rounds the corners itself.
//
// Run it from any directory after changing the drawing, and commit the images:
//
//   swift ios/Icons/generate-app-icons.swift

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

private enum IconError: Error {
  case drawing(String)
  case writing(URL)
}

private enum Cell {
  // One line in the drawing's own units, with y growing downward. The icon
  // scales and centers it.
  static let line: [CGPoint] = [
    // The cell, from the open end of its right side around to its upper right
    // corner.
    CGPoint(x: 260, y: 30), CGPoint(x: 260, y: 150), CGPoint(x: 0, y: 300),
    CGPoint(x: -260, y: 150), CGPoint(x: -260, y: -150), CGPoint(x: 0, y: -300),
    CGPoint(x: 260, y: -150),
    // The checkmark, from that corner down to its foot and up its short arm.
    CGPoint(x: -20, y: 105), CGPoint(x: -125, y: -5),
  ]
  static let lineWidth: CGFloat = 72

  // The line's outline, to fill, with round ends and joins.
  static var path: CGPath {
    let path = CGMutablePath()
    path.addLines(between: line)
    return path.copy(
      strokingWithWidth: lineWidth,
      lineCap: .round,
      lineJoin: .round,
      miterLimit: 10
    )
  }
}

// The icon's side, and the drawing's longer side in it, in pixels.
private let iconSide = 1024
private let drawingSpan: CGFloat = 672

private func color(_ hex: Int) -> CGColor {
  CGColor(
    srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
    green: CGFloat((hex >> 8) & 0xFF) / 255,
    blue: CGFloat(hex & 0xFF) / 255,
    alpha: 1
  )
}

private func drawIcon(background: Int) throws -> CGImage {
  guard let space = CGColorSpace(name: CGColorSpace.sRGB),
    let context = CGContext(
      data: nil,
      width: iconSide,
      height: iconSide,
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: space,
      // No alpha channel, so the PNG has none.
      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )
  else {
    throw IconError.drawing("couldn't create an sRGB bitmap context")
  }
  let side = CGFloat(iconSide)
  context.setFillColor(color(background))
  context.fill(CGRect(x: 0, y: 0, width: side, height: side))

  // Center the drawing, scaled to its span and flipped so y grows downward.
  let cell = Cell.path
  let bounds = cell.boundingBoxOfPath
  let scale = drawingSpan / max(bounds.width, bounds.height)
  context.translateBy(x: side / 2, y: side / 2)
  context.scaleBy(x: scale, y: -scale)
  context.translateBy(x: -bounds.midX, y: -bounds.midY)
  context.addPath(cell)
  context.setFillColor(color(0xFFFFFF))
  context.fillPath()

  guard let image = context.makeImage() else {
    throw IconError.drawing("couldn't make the image")
  }
  return image
}

private func writePNG(_ image: CGImage, to url: URL) throws {
  guard
    let destination = CGImageDestinationCreateWithURL(
      url as CFURL,
      UTType.png.identifier as CFString,
      1,
      nil
    )
  else {
    throw IconError.writing(url)
  }
  CGImageDestinationAddImage(destination, image, nil)
  guard CGImageDestinationFinalize(destination) else {
    throw IconError.writing(url)
  }
}

let assets = URL(fileURLWithPath: #filePath)
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .appending(path: "Honeydo/Assets.xcassets")
// Each icon set's name, which the variants' .xcconfig files pick, and its
// background: a honey between the accent's light and dark values, and the
// accent's dark-mode value.
let icons = [("AppIcon", 0xD07C00), ("DevAppIcon", 0xFFC24D)]

do {
  for (name, background) in icons {
    let url = assets.appending(path: "\(name).appiconset/\(name).png")
    try writePNG(try drawIcon(background: background), to: url)
    print("Wrote \(url.path)")
  }
} catch {
  FileHandle.standardError.write(Data("generate-app-icons: \(error)\n".utf8))
  exit(1)
}
