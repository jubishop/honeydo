import AppSync
import Foundation

// Another task that checking one off schedules, in place of the same one: which template makes its next
// entry, and how long after.
public struct Pick: Hashable, Sendable {
  public let template: UUID
  // How long after the check-off, as a repeat after it's done counts it.
  public let every: Int
  public let unit: RepeatRule.Unit
  // The time zone it was set in, which its days and the clock times of the entry go by.
  public let zone: String

  public init(template: UUID, every: Int, _ unit: RepeatRule.Unit, zone: String) {
    self.template = template
    self.every = every
    self.unit = unit
    self.zone = zone
  }

  public var calendar: Calendar { .inZone(zone) }

  // The day that the wait ends on, once it begins on another.
  public func day(after day: Day) -> Day { day.adding(every, unit) }

  // The day it begins on when a task on this turn is skipped at a time: that day, or the turn's own while
  // that is still ahead, so that skipping early passes over it too.
  public func day(skipping turn: Turn, at time: Date) -> Day {
    let day = Day(time, in: calendar)
    return (turn.start ?? turn.due).map { max(day, $0.day(in: calendar)) } ?? day
  }
}

// How a record holds it, in the field of the rule that it takes the place of. A build from before templates
// can't read it, and so takes the task for an ordinary one.
extension Pick {
  // What it has in place of a rule's "schedule" or "done".
  public static let from = "another"
  private static let template = "template"

  // Nil for null, for a rule, and for what isn't either.
  public init?(_ value: FieldValue) {
    guard case .object(var members) = value, members["from"] == .string(Self.from),
      case .string(let text)? = members[Self.template], let template = UUID(uuidString: text)
    else { return nil }
    members["from"] = .string("done")
    guard let rule = RepeatRule(.object(members)) else { return nil }
    self.init(template: template, every: rule.every, rule.unit, zone: rule.zone)
  }

  public var value: FieldValue {
    .object([
      "from": .string(Self.from), Self.template: .string(template.uuidString),
      "every": .integer(every), "unit": .string(unit.rawValue), "zone": .string(zone),
    ])
  }
}

extension SyncRecord {
  // What checking it off schedules when that is another task. One in a project schedules nothing.
  public var pick: Pick? { projectID == nil ? Pick(value(.repeats)) : nil }
}
