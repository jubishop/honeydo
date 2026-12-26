import AppSync
import AppSyncPhone
import Foundation
import HoneydoSync

// What a UI test asks of Honeydo Dev at launch, through its environment. Release builds ignore it.
public struct TestLaunch: Equatable, Sendable {
  // `HONEYDO_FRESH_DATA=1`: start from an empty database, as on first launch.
  let freshData: Bool
  // `HONEYDO_ANIMATIONS=0`: change UIKit's views without animating them.
  public let animates: Bool
  // `HONEYDO_NOW=<milliseconds since the Unix epoch>`: the app's fixed time.
  let now: Date?
  // `HONEYDO_SAMPLE_TASKS=1`: hold the tasks in `SampleTasks`, as if the second person's phone had
  // sent them.
  let sampleTasks: Bool

  public init(environment: [String: String], variant: AppConfiguration.Variant) {
    let environment = variant == .dev ? environment : [:]
    freshData = environment["HONEYDO_FRESH_DATA"] == "1"
    animates = environment["HONEYDO_ANIMATIONS"] != "0"
    sampleTasks = environment["HONEYDO_SAMPLE_TASKS"] == "1"
    if let text = environment["HONEYDO_NOW"], let milliseconds = Int(text) {
      now = Date(timeIntervalSince1970: Double(milliseconds) / 1000)
    } else {
      now = nil
    }
  }

  // Opens the household on the app's database in `directory`, which it empties first for fresh data,
  // on the phone that iOS identifies as `device`.
  public func openHousehold(in directory: URL, device: UUID?) throws -> Household {
    if freshData, FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)) {
      try FileManager.default.removeItem(at: directory)
    }
    let time = now.map(TimeSource.fixed) ?? .system
    let household = try Household(
      database: AppDatabase(directory: directory),
      device: device,
      time: time,
      names: .madeUp
    )
    if sampleTasks { try household.store.receive(SampleTasks.records(at: time.milliseconds)) }
    return household
  }
}

// Made-up tasks by the second person: one assigned to the owner, and an open one and a completed one
// on their own list.
enum SampleTasks {
  static func records(at now: Int) -> [SyncRecord] {
    let hour = 3_600_000
    let tasks: [(Person, [FieldName: FieldValue])] = [
      (
        .owner,
        [
          .title: .string("Pick up the cake"), .assignedBy: .id(Person.second.id),
          .note: .string("Ask for candles"), .due: .integer(now + 24 * hour),
          .notifyWhenDue: .bool(true),
        ]
      ),
      (.second, [.title: .string("Book the dentist"), .note: .string("Any morning works")]),
      (.second, [.title: .string("Return the drill"), .completedAt: .integer(now - hour)]),
    ]
    return tasks.enumerated()
      .map { index, task in
        let clock = SyncClock(time: now - 2 * hour, counter: index, phone: id(0))
        let values = task.1.merging([
          .list: .id(task.0.id), .position: .string("\(clock.time)50000\(index + 1)"),
        ]) { $1 }
        return SyncRecord(
          type: .task,
          id: id(UInt8(index + 1)),
          fields: values.mapValues { SyncField($0, clock: clock) }
        )
      }
  }

  private static func id(_ number: UInt8) -> UUID {
    UUID(uuid: (0x5A, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, number))
  }
}
