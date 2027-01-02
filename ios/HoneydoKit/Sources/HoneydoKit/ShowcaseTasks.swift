import AppSync
import Foundation
import HoneydoSync

// Made-up tasks for the app's screenshots, with at least one of everything they show: both people's own tasks
// and ones they assigned each other, projects, checklists, repeating tasks, one of them with a history, a
// private task, a photo, and tasks that are overdue, still to start, in Someday, completed, or deleted.
struct ShowcaseTasks {
  private static let hour = 3_600_000
  private static let day = 24 * hour

  // The time that the tasks are recent at, in milliseconds since the Unix epoch.
  private let now: Int
  private let today: Day

  static func records(at now: Int) -> [SyncRecord] { ShowcaseTasks(now: now).records }

  private init(now: Int) {
    self.now = now
    today = Day(Date(milliseconds: now), in: .phone)
  }

  private var records: [SyncRecord] {
    let (cabin, garden) = (id(1), id(2))
    // Those of a list go from the top down, and so do those of a project, whose first has the least position.
    let listed: [Task] = lists(cabin: cabin, garden: garden).reversed()
    let tasks = listed + projectTasks(cabin: cabin, garden: garden)
    return tasks.enumerated()
      .map { index, task in
        let clock = SyncClock(time: now - task.age, counter: index, phone: id(0))
        let position: [FieldName: FieldValue] = [
          .title: .string(task.title), .position: .string("\(now)5\(index + 100)1"),
        ]
        return SyncRecord(
          type: .task,
          id: task.id ?? id(UInt8(index + 100)),
          fields: task.fields.merging(position) { $1 }.mapValues { SyncField($0, clock: clock) }
        )
      }
  }

  private struct Task {
    let title: String
    let fields: [FieldName: FieldValue]
    var id: UUID?
    // How long ago all of it was written.
    var age = 2 * ShowcaseTasks.hour
  }

  private func lists(cabin: UUID, garden: UUID) -> [Task] {
    own(cabin: cabin) + ownInOtherGroups + others(garden: garden)
  }

  // The owner's open tasks.
  private func own(cabin: UUID) -> [Task] {
    let kitchen = kitchenHistory
    return [
      task(
        "Buy paint for the hall",
        [
          .assignedBy: .id(Person.second.id), .due: time(0, 16, 30), .notifyWhenDue: .bool(true),
          .note: .string("The middle one, in eggshell.\nhttps://paint.example/honey-oak"),
          .photo: .string(PhotoAddress.of(SamplePicture.ofPaint)),
          .checklist: checklist(20, ["Two gallons": true, "Rollers": false, "Drop cloth": false]),
        ]
      ),
      Task(
        title: "Weekend at the cabin",
        fields: [
          .list: .id(Person.owner.id), .isProject: .bool(true), .due: date(6),
        ],
        id: cabin
      ),
      task(
        "Clean the kitchen",
        [
          .due: date(0), .repeats: weekly(0, missed: .move),
          .history: kitchen.times.value, .itemHistory: kitchen.items.value,
          .checklist: checklist(
            30,
            ["Wipe the counters": true, "Scrub the sink": false, "Mop the floor": false]
          ),
        ]
      ),
      task("Return the library books", [.due: date(-1)]),
      task("Take out the recycling", [.due: time(3, 19, 0), .repeats: weekly(3, missed: .keep)]),
      task(
        "Book the car service",
        [
          .due: time(2, 9, 0), .notifyWhenDue: .bool(true),
          .remindEvery: RemindInterval(every: 2, .hour, zone: zone).value,
        ]
      ),
      task("Order Sam's birthday present", [.markedPrivate: .bool(true), .due: date(11)]),
      task("Fix the squeaky door"),
    ]
  }

  // The owner's that are still to start, in Someday, completed, or deleted.
  private var ownInOtherGroups: [Task] {
    [
      task("Cover the patio furniture", [.start: date(22)]),
      task("Renew the passports", [.start: date(35), .due: date(80)]),
      task("Build a treehouse", [.someday: .bool(true)]),
      task(
        "Sort the old photos",
        [
          .someday: .bool(true),
          .checklist: checklist(
            60,
            [
              "Scan the albums": true, "Name the people": true, "Pick the best": false,
              "Order prints": false, "Make a book": false,
            ]
          ),
        ]
      ),
      task("Learn to make sourdough", [.someday: .bool(true)]),
      task("Replace the smoke alarm battery", completed(by: .second, 3 * Self.hour)),
      task("Hang the new shelves", completed(by: .owner, 2 * Self.day)),
      task(
        "Sell the old bikes",
        [.deleted: .bool(true), .deletedBy: .id(Person.second.id)],
        age: 4 * Self.day
      ),
    ]
  }

  // The second person's.
  private func others(garden: UUID) -> [Task] {
    let assigned = FieldValue.id(Person.owner.id)
    return [
      task(
        "Pick up the dry cleaning",
        of: .second,
        [.assignedBy: assigned, .due: time(0, 12, 0), .notifyWhenDue: .bool(true)]
      ),
      Task(
        title: "Plant the garden beds",
        fields: [.list: .id(Person.second.id), .isProject: .bool(true), .due: date(15)],
        id: garden
      ),
      task(
        "Water the plants",
        of: .second,
        [
          .due: date(1),
          .repeats: RepeatRule(every: 3, .done(.day), zone: zone).value,
        ]
      ),
      task("Book the dentist", of: .second, [.due: date(4)]),
      task(
        "Plan the birthday dinner",
        of: .second,
        [
          .checklist: checklist(
            40,
            ["Invite everyone": true, "Choose the menu": true, "Order the cake": false]
          )
        ]
      ),
      task("Call the plumber", of: .second, [.assignedBy: assigned, .due: time(2, 10, 0)]),
      task("Choose a movie for Friday", of: .second),
      task("Order the cat food", of: .second, completed(by: .owner, 5 * Self.hour)),
    ]
  }

  private func projectTasks(cabin: UUID, garden: UUID) -> [Task] {
    [
      task("Reserve the kennel", completed(by: .owner, Self.day), in: cabin),
      task("Check the tires", completed(by: .second, Self.day), in: cabin),
      task(
        "Pack the cooler",
        [.checklist: checklist(50, ["Drinks": true, "Breakfast": true, "Ice": false])],
        in: cabin
      ),
      task("Buy firewood", [.note: .string("Two bundles are plenty.")], in: cabin),
      task("Charge the lanterns", in: cabin),
      task("Download the trail map", in: cabin),
      task("Order the bulbs", of: .second, completed(by: .second, Self.day), in: garden),
      task("Turn the soil", of: .second, in: garden),
      task("Mulch the paths", of: .second, in: garden),
    ]
  }

  private func task(
    _ title: String,
    of person: Person = .owner,
    _ fields: [FieldName: FieldValue] = [:],
    in project: UUID? = nil,
    age: Int = 2 * hour
  ) -> Task {
    var fields = fields
    fields[.list] = .id(person.id)
    if let project { fields[.project] = .id(project) }
    return Task(title: title, fields: fields, age: age)
  }

  private func completed(by person: Person, _ age: Int) -> [FieldName: FieldValue] {
    [.completedAt: .integer(now - age), .completedBy: .id(person.id)]
  }

  // The date this many days from today.
  private func date(_ days: Int) -> FieldValue { .string(today.adding(days: days).text) }

  // A time on the day this many days from today.
  private func time(_ days: Int, _ hour: Int, _ minute: Int) -> FieldValue {
    .integer(milliseconds(days, hour, minute))
  }

  private func milliseconds(_ days: Int, _ hour: Int, _ minute: Int) -> Int {
    today.adding(days: days).start(in: .phone).milliseconds + hour * Self.hour + minute * 60_000
  }

  private var zone: String { Calendar.phone.timeZone.identifier }

  // Every week, on the weekday this many days from today.
  private func weekly(_ days: Int, missed: RepeatRule.Missed) -> FieldValue {
    let weekday = today.adding(days: days).weekday
    return RepeatRule(every: 1, .schedule(.week([weekday]), missed: missed), zone: zone).value
  }

  // Of the kitchen: four turns done, and one between them that nobody finished.
  private var kitchenHistory: (times: History, items: ItemHistory) {
    var (times, items) = (History(), ItemHistory())
    func turn(_ checked: [Bool]) -> [ItemHistory.Item] {
      zip(["Wipe the counters", "Scrub the sink", "Mop the floor"], checked)
        .map { ItemHistory.Item(text: $0, isChecked: $1) }
    }
    func add(_ days: Int, _ hour: Int, _ minute: Int, _ checked: [Bool]) {
      let time = milliseconds(days, hour, minute)
      times.add(time, undo: History.Undo(turn: Turn()))
      items.add(.done(time), turn(checked))
    }
    add(-35, 10, 5, [true, true, true])
    add(-28, 11, 20, [true, true, true])
    items.add(.missed(today.adding(days: -21)), turn([true, false, false]))
    add(-14, 9, 50, [true, true, false])
    add(-7, 10, 40, [true, true, true])
    return (times, items)
  }

  // Items by their text, from the top, and whether each is checked off. Their IDs begin at `first`.
  private func checklist(_ first: UInt8, _ items: KeyValuePairs<String, Bool>) -> FieldValue {
    let clock = SyncClock(time: now - 2 * Self.hour, counter: 0, phone: id(0))
    let held = items.enumerated()
      .map { index, item in
        let fields: [FieldName: FieldValue] = [
          .text: .string(item.key), .done: .bool(item.value), .position: .string("\(index + 1)"),
        ]
        return (
          id(first + UInt8(index)), SyncItem.held(fields.mapValues { SyncField($0, clock: clock) })
        )
      }
    return .items(Dictionary(uniqueKeysWithValues: held))
  }

  private func id(_ number: UInt8) -> UUID {
    UUID(uuid: (0x5C, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, number))
  }
}
