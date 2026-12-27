import AppSync
import Foundation

extension SyncAPI.Path {
  public static let devices = "/v1/devices"

  public static func device(_ install: UUID) -> String { "\(devices)/\(install.uuidString)" }
}

// Which of Apple's push services a build's tokens come from, as its entitlement decides.
public enum PushEnvironment: String, Hashable, Sendable, Codable, CaseIterable {
  case sandbox
  case production
}

// PUT /v1/devices/<install ID>: where to send the notifications of the person who uses this install.
public struct DeviceRegistration: Hashable, Sendable, Codable {
  // The app's token from Apple, in hexadecimal.
  public var token: String
  public var environment: PushEnvironment
  // The build's bundle ID.
  public var topic: String
  // The phone's time zone, such as "America/Los_Angeles", which says when its day ends.
  public var timeZone: String

  public init(token: String, environment: PushEnvironment, topic: String, timeZone: String) {
    self.token = token
    self.environment = environment
    self.topic = topic
    self.timeZone = timeZone
  }
}

// What a notification is about, which decides the buttons the app gives it.
public enum PushCategory: String, Hashable, Sendable, Codable, CaseIterable {
  // A task's due time, another time chosen for it, or a snooze's end came.
  case reminder = "REMINDER"
  // The other person assigned the task.
  case assigned = "ASSIGNED"
  // The other person finished a task that this one assigned them.
  case done = "DONE"
}

// The payload's key for the ID of the task that a notification is about.
public let pushTaskKey = "taskID"

// Its key for the date of a repeating task's turn, such as "2026-12-25", by which a phone tells whether
// the task has moved on.
public let pushTurnKey = "turn"
