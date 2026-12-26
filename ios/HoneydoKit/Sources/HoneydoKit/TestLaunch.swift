import AppSyncPhone
import Foundation
import GRDB

// What a UI test asks of Honeydo Dev at launch, through its environment. Release builds ignore it.
public struct TestLaunch: Equatable, Sendable {
  // `HONEYDO_FRESH_DATA=1`: start from an empty database, as on first launch.
  let freshData: Bool
  // `HONEYDO_LOCKED=1`: fail the first try at the database as before the phone's first unlock.
  public let isLocked: Bool
  // `HONEYDO_ANIMATIONS=0`: change UIKit's views without animating them.
  public let animates: Bool
  // `HONEYDO_NOW=<milliseconds since the Unix epoch>`: the app's fixed time.
  let now: Date?
  // `HONEYDO_FAKE_SERVER=<accepting, sample-tasks, offline, or update-required>`: sync with an
  // in-process fake server instead of the network.
  let fakeServer: FakeServer?
  // `HONEYDO_NOTIFICATIONS=<allowed or denied>`: notifications that never reach iOS, which then asks
  // the person nothing.
  let notifications: FakeNotificationSystem.Permission?
  // `HONEYDO_NOTIFICATION_TAP=<task ID>`: open this task, as if the person had launched the app by
  // tapping its notification.
  public let tapped: UUID?

  public init(environment: [String: String], variant: AppConfiguration.Variant) {
    let environment = variant == .dev ? environment : [:]
    freshData = environment["HONEYDO_FRESH_DATA"] == "1"
    isLocked = environment["HONEYDO_LOCKED"] == "1"
    animates = environment["HONEYDO_ANIMATIONS"] != "0"
    fakeServer = environment["HONEYDO_FAKE_SERVER"].flatMap(FakeServer.init(rawValue:))
    notifications = environment["HONEYDO_NOTIFICATIONS"]
      .flatMap(FakeNotificationSystem.Permission.init(rawValue:))
    tapped = environment["HONEYDO_NOTIFICATION_TAP"].flatMap(UUID.init(uuidString:))
    if let text = environment["HONEYDO_NOW"], let milliseconds = Int(text) {
      now = Date(timeIntervalSince1970: Double(milliseconds) / 1000)
    } else {
      now = nil
    }
  }

  // What opening the database throws until the phone's first unlock.
  public static let lockedError: any Error = DatabaseError(resultCode: .SQLITE_AUTH)

  private var time: TimeSource { now.map(TimeSource.fixed) ?? .system }

  // The fake server's transport, or the network's.
  public var transport: any HTTPTransport {
    fakeServer?.transport(at: time.milliseconds) ?? URLSessionTransport()
  }

  // The stand-in for iOS's notifications, or nil for iOS's own.
  @MainActor public var notificationSystem: (any NotificationSystem)? {
    guard let notifications else { return nil }
    return FakeNotificationSystem(notifications)
  }

  // What the photo library gives beside a fake server, in place of the system's photo picker.
  public var samplePicture: Data? { fakeServer == nil ? nil : SamplePicture.fromLibrary }

  // Beside a fake server, feedback goes nowhere. Otherwise it goes by the build's own sender, which
  // only a build that reports has.
  public func feedback(_ sender: (any FeedbackSender)?) -> (any FeedbackSender)? {
    fakeServer == nil ? sender : FakeFeedbackSender()
  }

  // Opens the household on the app's database in `directory`, which it empties first for fresh data,
  // on the phone that iOS identifies as `device`.
  public func openHousehold(in directory: URL, device: UUID?) throws -> Household {
    if freshData, FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)) {
      try FileManager.default.removeItem(at: directory)
    }
    return try Household(
      database: AppDatabase(directory: directory),
      device: device,
      time: time
    )
  }
}
