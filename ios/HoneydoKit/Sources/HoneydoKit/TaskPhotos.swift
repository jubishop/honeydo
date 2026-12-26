import AppSyncPhone
import CoreGraphics
import Foundation
import GRDB
import Observation
import os

// A task's photo, as the app shows it.
public enum TaskPhoto: Hashable, Sendable {
  // One this phone holds, by its address.
  case held(String)
  // One the form has yet to save.
  case new(PreparedPhoto)

  var address: String {
    switch self {
    case .held(let address): address
    case .new(let photo): photo.address
    }
  }
}

// What every photo on screen draws from: the photos this phone holds, decoded at the size they show
// and kept while memory allows.
@MainActor
@Observable
public final class TaskPhotos {
  // How large a photo shows, by the most pixels on its long side.
  public enum Size: Int, Sendable {
    // Beside a task's title, where even a wide photo fills a square.
    case thumbnail = 400
    // As large as any photo is.
    case full = 1_600
  }

  // The picture a UI test has the library give, in place of the system's photo picker.
  public let samplePicture: Data?
  private let household: Household
  @ObservationIgnored private let decoded = NSCache<NSString, CGImage>()
  private let logger = Logger(subsystem: "com.artisanalsoftware.Honeydo", category: "photos")

  init(household: Household, samplePicture: Data? = nil) {
    self.household = household
    self.samplePicture = samplePicture
    decoded.totalCostLimit = 64 * 1_048_576
  }

  // The photo decoded at this size, if it already was.
  public func image(of photo: TaskPhoto, _ size: Size) -> CGImage? {
    decoded.object(forKey: Self.key(photo, size))
  }

  // Decodes the photo at this size, or returns nil when the phone no longer holds it or can't read
  // it.
  public func load(_ photo: TaskPhoto, _ size: Size) async -> CGImage? {
    if let image = image(of: photo, size) { return image }
    do {
      guard let jpeg = try await jpeg(of: photo),
        let image = await PhotoPreparation.preview(of: jpeg, longSide: size.rawValue)
      else { return nil }
      decoded.setObject(
        image,
        forKey: Self.key(photo, size),
        cost: image.bytesPerRow * image.height
      )
      return image
    } catch {
      let error = error as NSError
      logger.error("Couldn't read a photo: \(error.domain, privacy: .public) \(error.code)")
      return nil
    }
  }

  private func jpeg(of photo: TaskPhoto) async throws -> Data? {
    switch photo {
    case .new(let photo): return photo.jpeg
    case .held(let address):
      return try await household.store.writer.read { db in try HeldPhotos.jpeg(address, in: db) }
    }
  }

  private static func key(_ photo: TaskPhoto, _ size: Size) -> NSString {
    "\(photo.address) \(size.rawValue)" as NSString
  }
}
