import AppSync
import Foundation
import HoneydoSync
import Testing

private let losAngeles = "America/Los_Angeles"

private func calendar(_ zone: String) -> Calendar {
  guard let timeZone = TimeZone(identifier: zone) else { fatalError("No \(zone)") }
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = timeZone
  return calendar
}

// A clock time in a time zone, such as "2026-12-22 17:00", in milliseconds since the Unix epoch.
private func at(_ text: String, in zone: String = losAngeles) -> Int {
  let parts = text.split(separator: " ")
  let clock = parts[1].split(separator: ":").compactMap { Int($0) }
  guard let day = Day(String(parts[0])),
    let time = calendar(zone)
      .date(
        bySettingHour: clock[0],
        minute: clock[1],
        second: 0,
        of: day.start(in: calendar(zone))
      )
  else { fatalError("There is no \(text)") }
  return time.milliseconds
}

private func every(_ count: Int, _ unit: RemindInterval.Unit) -> RemindInterval {
  RemindInterval(every: count, unit, zone: losAngeles)
}

// When a reminder comes back, and how a record holds how often.
struct RemindIntervalTests {
  // The first of those that follow a reminder, for someone in this time zone.
  private static func repeats(
    _ interval: RemindInterval,
    after first: String,
    in zone: String = losAngeles,
    upTo count: Int
  ) -> [Int] {
    var times: [Int] = []
    var last = at(first)
    for _ in 0..<count {
      last = interval.repeats(around: last, from: at(first), in: calendar(zone)).next
      times.append(last)
    }
    return times
  }

  @Test(
    arguments: [
      (every(1, .day), "2026-12-25 18:00", ["2026-12-26 18:00", "2026-12-27 18:00"]),
      (every(3, .day), "2026-12-25 23:30", ["2026-12-28 23:30", "2026-12-31 23:30"]),
      (every(2, .week), "2026-12-25 09:00", ["2027-01-08 09:00", "2027-01-22 09:00"]),
      // A month too short for the day has it on its last one, and the next has it back.
      (
        every(1, .month), "2026-12-31 09:00",
        ["2027-01-31 09:00", "2027-02-28 09:00", "2027-03-31 09:00"]
      ),
      (every(1, .year), "2028-02-29 09:00", ["2029-02-28 09:00", "2030-02-28 09:00"]),
      // The clocks go forward on March 14 and back on November 7. A day keeps its clock time, and
      // hours don't.
      (every(1, .day), "2027-03-13 09:00", ["2027-03-14 09:00", "2027-03-15 09:00"]),
      (every(1, .day), "2027-11-06 09:00", ["2027-11-07 09:00", "2027-11-08 09:00"]),
      (every(24, .hour), "2027-03-13 09:00", ["2027-03-14 10:00", "2027-03-15 10:00"]),
      (every(24, .hour), "2027-11-06 09:00", ["2027-11-07 08:00", "2027-11-08 08:00"]),
    ] as [(RemindInterval, String, [String])]
  )
  func comesBackEverySoOften(interval: RemindInterval, first: String, expected: [String]) {
    #expect(
      Self.repeats(interval, after: first, upTo: expected.count) == expected.map { at($0) }
    )
  }

  // One that would come from 10:00 PM on waits for 8:00 AM, and the interval counts on from there.
  @Test(
    arguments: [
      (2, "2026-12-25 18:00", ["2026-12-25 20:00", "2026-12-26 08:00", "2026-12-26 10:00"]),
      (
        3, "2026-12-25 15:30",
        ["2026-12-25 18:30", "2026-12-25 21:30", "2026-12-26 08:00", "2026-12-26 11:00"]
      ),
      // At the very ends of the night.
      (1, "2026-12-25 20:00", ["2026-12-25 21:00", "2026-12-26 08:00", "2026-12-26 09:00"]),
      (12, "2026-12-25 20:00", ["2026-12-26 08:00", "2026-12-26 20:00", "2026-12-27 08:00"]),
      (12, "2026-12-25 19:59", ["2026-12-26 08:00", "2026-12-26 20:00"]),
      // The first comes at its own time, even at night.
      (2, "2026-12-25 23:00", ["2026-12-26 08:00", "2026-12-26 10:00"]),
      (2, "2026-12-26 06:30", ["2026-12-26 08:30", "2026-12-26 10:30"]),
      // Long ones pass over nights until one holds them.
      (23, "2026-12-25 10:00", ["2026-12-26 09:00", "2026-12-27 08:00", "2026-12-28 08:00"]),
      (14, "2026-12-25 08:00", ["2026-12-26 08:00", "2026-12-27 08:00"]),
      // On the nights that the clocks change.
      (2, "2027-03-13 20:00", ["2027-03-14 08:00", "2027-03-14 10:00"]),
      (2, "2027-11-06 20:00", ["2027-11-07 08:00", "2027-11-07 10:00"]),
      (12, "2027-03-13 20:30", ["2027-03-14 09:30", "2027-03-14 21:30", "2027-03-15 09:30"]),
      (12, "2027-11-06 20:30", ["2027-11-07 08:00", "2027-11-07 20:00"]),
    ] as [(Int, String, [String])]
  )
  func pausesOvernight(hours: Int, first: String, expected: [String]) {
    #expect(
      Self.repeats(every(hours, .hour), after: first, upTo: expected.count)
        == expected.map { at($0) }
    )
  }

  // The same by the rule alone, one after another, for every such interval, across each change of the clocks.
  @Test(arguments: 1...23, ["2026-12-25", "2027-03-10", "2027-11-03"])
  func eachCountsOnFromTheLast(hours: Int, day: String) throws {
    let (interval, calendar) = (every(hours, .hour), calendar(losAngeles))
    for first in ["02:30", "08:00", "13:15", "21:45"].map({ at("\(day) \($0)") }) {
      var (last, time) = (nil as Int?, first)
      for _ in 0..<20 {
        let date = Date(milliseconds: time + hours * 3_600_000)
        let hour = calendar.component(.hour, from: date)
        var next = date
        if hour >= 22 || hour < 8 {
          let morning = Day(date, in: calendar).adding(days: hour < 8 ? 0 : 1)
          next = Date(milliseconds: at("\(morning.text) 08:00"))
        }
        for now in [time, (time + next.milliseconds) / 2, next.milliseconds - 1] {
          let found = interval.repeats(around: now, from: first, in: calendar)
          #expect(found.last == last && found.next == next.milliseconds)
        }
        (last, time) = (next.milliseconds, next.milliseconds)
      }
    }
  }

  // It is the person's night, wherever they are, while days go by where the interval was set.
  @Test func pausesForThePersonsNight() {
    let newYork = "America/New_York"
    #expect(
      Self.repeats(every(2, .hour), after: "2026-12-25 16:00", in: newYork, upTo: 3)
        == [
          at("2026-12-25 21:00", in: newYork), at("2026-12-26 08:00", in: newYork),
          at("2026-12-26 10:00", in: newYork),
        ]
    )
    #expect(
      Self.repeats(every(1, .day), after: "2027-10-30 09:00", in: "Europe/London", upTo: 1)
        == [at("2027-10-31 09:00")]
    )
  }

  @Test(
    arguments: [
      (every(23, .hour), true), (every(24, .hour), false), (every(1, .day), false),
    ]
  )
  func pausesOnlyUnderADay(interval: RemindInterval, pauses: Bool) {
    #expect(interval.pauses == pauses)
  }

  // Wherever a time falls, those on each side of it are the ones that stepping through finds.
  @Test(
    arguments: [
      every(1, .hour), every(5, .hour), every(12, .hour), every(13, .hour), every(36, .hour),
      every(1, .day), every(10, .day), every(1, .week), every(1, .month), every(5, .month),
      every(1, .year),
    ],
    ["2026-12-31 07:10", "2027-01-31 08:30", "2027-03-13 21:45", "2027-11-06 23:59"]
  )
  func findsThoseAroundATime(interval: RemindInterval, first: String) {
    let calendar = calendar(losAngeles)
    let times = Self.repeats(interval, after: first, upTo: 60)
    #expect(interval.repeats(around: at(first) - 1, from: at(first), in: calendar).last == nil)
    #expect(interval.repeats(around: times[0] - 1, from: at(first), in: calendar).last == nil)
    for (last, next) in zip(times, times.dropFirst()) {
      for time in [last, (last + next) / 2, next - 1] {
        let found = interval.repeats(around: time, from: at(first), in: calendar)
        #expect(found.last == last && found.next == next)
      }
    }
  }

  // Milliseconds of a snooze's end.
  @Test func keepsPartsOfASecond() {
    let first = at("2026-12-25 12:00") + 345
    let calendar = calendar(losAngeles)
    #expect(
      every(2, .hour).repeats(around: first, from: first, in: calendar).next == first + 7_200_000
    )
    #expect(
      every(1, .day).repeats(around: first, from: first, in: calendar).next == first + 86_400_000
    )
  }

  @Test func isHeldByARecord() {
    let interval = every(2, .hour)
    #expect(
      interval.value
        == .object(["every": .integer(2), "unit": .string("hour"), "zone": .string(losAngeles)])
    )
    #expect(RemindInterval(interval.value) == interval)
    #expect(RemindInterval(.null) == nil)
    for type in [RecordType.task, .template] {
      let clock = SyncClock(time: time(0), counter: 0, phone: Install.owners.id)
      var record = SyncRecord(
        type: type,
        id: uuid("7A000000-0000-4000-8000-000000000001"),
        fields: [.remindEvery: SyncField(interval.value, clock: clock)]
      )
      #expect(record.remindInterval == interval)
      // Its dates count for nothing in a project, so it has nothing to begin from.
      record.merge([.project: SyncField(.id(Install.owners.id), clock: clock)])
      #expect(record.remindInterval == nil)
    }
  }
}
