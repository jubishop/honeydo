import AppSync
import Foundation
import HoneydoSync

// Made-up projects by the second person: one that they assigned to the owner, which repeats each week and is
// due tomorrow, and one with a single task on their own list. The first was done six days ago, and left
// unfinished a week before that.
enum SampleProjects {
  private static let day = 86_400_000

  static func records(at now: Int) -> [SyncRecord] {
    let (cabin, beach) = (id(1), id(2))
    let due = Day(Date(milliseconds: now + day), in: .phone)
    let zone = Calendar.phone.timeZone.identifier
    let rule = RepeatRule(every: 1, .schedule(.week([due.weekday]), missed: .move), zone: zone)
    let history = history(at: now - 6 * day)
    let assigned: [FieldName: FieldValue] = [
      .list: .id(Person.owner.id), .assignedBy: .id(Person.second.id),
    ]
    let own: [FieldName: FieldValue] = [.list: .id(Person.second.id)]
    let tasks: [(UUID, [FieldName: FieldValue])] = [
      (
        cabin,
        assigned.merging([
          .title: .string("Open the cabin"), .isProject: .bool(true), .due: .string(due.text),
          .repeats: rule.value, .history: history.times.value, .itemHistory: history.items.value,
        ]) { $1 }
      ),
      (
        id(3),
        assigned.merging([
          .title: .string("Air out the rooms"), .project: .id(cabin),
          .completedAt: .integer(now - day / 24), .completedBy: .id(Person.second.id),
        ]) { $1 }
      ),
      (
        id(4),
        assigned.merging([
          .title: .string("Check the pipes"), .project: .id(cabin),
          .checklist: checklist(at: now - day / 24),
        ]) { $1 }
      ),
      (id(5), assigned.merging([.title: .string("Sweep the porch"), .project: .id(cabin)]) { $1 }),
      (beach, own.merging([.title: .string("Beach trip"), .isProject: .bool(true)]) { $1 }),
      (id(6), own.merging([.title: .string("Book the hotel"), .project: .id(beach)]) { $1 }),
    ]
    return tasks.enumerated()
      .map { index, task in
        let clock = SyncClock(time: now - day / 24, counter: index, phone: id(0))
        let position: [FieldName: FieldValue] = [
          .position: .string("\(clock.time)50000\(index + 1)")
        ]
        return SyncRecord(
          type: .task,
          id: task.0,
          fields: task.1.merging(position) { $1 }.mapValues { SyncField($0, clock: clock) }
        )
      }
  }

  // Of two items, the first of them checked off.
  private static func checklist(at time: Int) -> FieldValue {
    let clock = SyncClock(time: time, counter: 0, phone: id(0))
    let items = [("Kitchen", true), ("Bathroom", false)].enumerated()
      .map { index, item in
        let fields: [FieldName: FieldValue] = [
          .text: .string(item.0), .done: .bool(item.1), .position: .string("\(index + 1)"),
        ]
        let item = SyncItem.held(fields.mapValues { SyncField($0, clock: clock) })
        return (id(UInt8(index + 10)), item)
      }
    return .items(Dictionary(uniqueKeysWithValues: items))
  }

  private static func history(at time: Int) -> (times: History, items: ItemHistory) {
    // Which of the tasks and items were checked off, from the top.
    func turn(_ checked: [Bool]) -> [ItemHistory.Item] {
      [
        .init(text: "Air out the rooms", isChecked: checked[0]),
        .init(
          text: "Check the pipes",
          isChecked: checked[1],
          items: [
            .init(text: "Kitchen", isChecked: checked[2]),
            .init(text: "Bathroom", isChecked: checked[3]),
          ]
        ),
      ]
    }
    var (times, items) = (History(), ItemHistory())
    times.add(time, undo: History.Undo(turn: Turn()))
    let missed = Date(milliseconds: time - 7 * day)
    items.add(.missed(Day(missed, in: .phone)), turn([true, false, true, false]))
    items.add(.done(time), turn([true, true, true, true]))
    return (times, items)
  }

  private static func id(_ number: UInt8) -> UUID {
    UUID(uuid: (0x5B, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, number))
  }
}
