import AppSync
import Foundation
import HoneydoSync
import Testing

// What each person's phones receive: the tasks on their own list, and those on the other's that
// aren't private.
struct VisibilityTests {
  private static let gift = uuid("7A000000-0000-4000-8000-000000000001")
  private static let dishes = uuid("7A000000-0000-4000-8000-000000000002")

  private static func task(_ values: [FieldName: FieldValue]) -> SyncRecord {
    let clock = SyncClock(time: time(0), counter: 0, phone: Install.owners.id)
    return SyncRecord(
      type: .task,
      id: gift,
      fields: values.mapValues { SyncField($0, clock: clock) }
    )
  }

  // Each person's list works the same way for the other.
  @Test(arguments: [(Person.owner, Person.second), (.second, .owner)])
  func carriesWhatEachPersonMaySee(person: Person, other: Person) {
    let list = FieldValue.id(person.id)
    let (assigned, own) = (FieldValue.id(other.id), list)
    let cases: [(task: [FieldName: FieldValue], seesOther: Bool)] = [
      ([.list: list], true),
      ([.list: list, .markedPrivate: .bool(false)], true),
      ([.list: list, .markedPrivate: .bool(true)], false),
      ([.list: list, .assignedBy: assigned], true),
      // An assigned task is never private, whoever marks it so.
      ([.list: list, .assignedBy: assigned, .markedPrivate: .bool(true)], true),
      // One that its person moved to their list is theirs.
      ([.list: list, .assignedBy: own], true),
      ([.list: list, .assignedBy: own, .markedPrivate: .bool(true)], false),
      // The other person's phones hear that a task is done or gone only if they had it.
      ([.list: list, .completedAt: .integer(time(5))], true),
      ([.list: list, .markedPrivate: .bool(true), .completedAt: .integer(time(5))], false),
      ([.list: list, .deleted: .bool(true)], true),
      ([.list: list, .markedPrivate: .bool(true), .deleted: .bool(true)], false),
    ]
    for (values, seesOther) in cases {
      let task = Self.task(values)
      #expect(isCarried(task, to: person), "\(values)")
      #expect(isCarried(task, to: other) == seesOther, "\(values)")
      #expect(task.isPrivate == !seesOther, "\(values)")
    }
  }

  // The writes that made a task on Ben's list, the oldest first, whatever phones made them, and what they
  // come to.
  struct Marked: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let writes: [[FieldName: FieldValue]]
    var isAssigned = false
    var isPrivate = false
  }

  private static let (ann, ben) = (Person.owner, Person.second)
  private static let (bens, byAnn, byBen): (Write, Write, Write) = (
    [.list: .id(ben.id)], [.assignedBy: .id(ann.id)], [.assignedBy: .id(ben.id)]
  )
  // What a build from before each person had a mark of their own writes.
  private static let (hides, shows): (Write, Write) = (
    [.markedPrivate: .bool(true)], [.markedPrivate: .bool(false)]
  )
  private typealias Write = [FieldName: FieldValue]

  private static let marked: [Marked] = [
    Marked(
      testDescription: "Hidden after his other phone moved it over and back",
      writes: [bens, bens + byBen + ben.marking(false), ben.marking(true)],
      isPrivate: true
    ),
    Marked(
      testDescription: "Taken and hidden before Ann hides it",
      writes: [bens + byBen + ben.marking(true), ann.marking(true)],
      isPrivate: true
    ),
    Marked(
      testDescription: "Taken and hidden before Ann, who had it back before, hides it",
      writes: [bens + byBen + ben.marking(true), byAnn + ann.marking(true)],
      isPrivate: true
    ),
    Marked(
      testDescription: "Taken before Ann, who had it back before, hides it",
      writes: [bens + byBen + ben.marking(false), byAnn + ann.marking(true)]
    ),
    Marked(
      testDescription: "Assigned before he hides it",
      writes: [bens + byAnn + shows, ben.marking(true)],
      isAssigned: true
    ),
    Marked(
      testDescription: "Assigned before Ann hides it on her other phone",
      writes: [bens + byAnn + shows, byAnn + ann.marking(true)],
      isAssigned: true
    ),
    Marked(
      testDescription: "Assigned after he had hidden it, then taken out of a project",
      writes: [bens + byBen + ben.marking(true), bens + byAnn + shows, bens],
      isAssigned: true
    ),
    Marked(
      testDescription:
        "Put into his hidden project after Ann took it, then hidden on his other phone",
      writes: [byAnn + ann.marking(false), bens + ben.marking(true), ben.marking(true)],
      isPrivate: true
    ),
    Marked(
      testDescription: "Put into his hidden project after Ann took it, then shown",
      writes: [byAnn + ann.marking(false), bens + ben.marking(true), ben.marking(false)]
    ),
    Marked(testDescription: "Hidden by an older build", writes: [bens, hides], isPrivate: true),
    Marked(
      testDescription: "Hidden by an older build after he took it",
      writes: [bens + byBen + shows, byBen + hides],
      isPrivate: true
    ),
    Marked(
      testDescription: "Put into his hidden project by an older build after Ann took it",
      writes: [byAnn + shows, bens + hides],
      isPrivate: true
    ),
    Marked(
      testDescription: "Hidden by an older build that hadn't heard that he or Ann moved it",
      writes: [bens + byBen + shows, hides]
    ),
    Marked(
      testDescription: "Hidden by such a build after he hid it",
      writes: [bens + byBen + ben.marking(true), hides],
      isPrivate: true
    ),
    Marked(
      testDescription: "Shown by an older build after he hid it",
      writes: [bens, ben.marking(true), shows]
    ),
  ]

  @Test(arguments: marked)
  func goesByTheMarkOfWhoseListItIsOn(marked: Marked) {
    var task = SyncRecord(type: .task, id: Self.gift)
    for (minute, write) in marked.writes.enumerated() {
      let clock = SyncClock(time: time(minute), counter: 0, phone: Install.owners.id)
      task.merge(write.mapValues { SyncField($0, clock: clock) })
    }
    #expect(task.assigner == (marked.isAssigned ? Self.ann.id : nil))
    #expect(task.isPrivate == marked.isPrivate)
    #expect(isCarried(task, to: Self.ann) == !marked.isPrivate)
    #expect(isCarried(task, to: Self.ben))
  }

  // As when a notification's button wrote to a task the server doesn't have.
  @Test func carriesNoTaskWithoutAList() {
    let tasks: [[FieldName: FieldValue]] = [
      [:], [.title: .string("Gift")], [.markedPrivate: .bool(true)],
    ]
    for values in tasks {
      for person in Person.allCases {
        #expect(!isCarried(Self.task(values), to: person), "\(values)")
      }
    }
  }

  // The other person's phone never holds it, whatever is written to it.
  @Test func aTaskPrivateFromTheStartStaysOnItsPersonsPhones() throws {
    var home = Household()
    home[.seconds].add(Self.gift, "Gift", at: 0, [.markedPrivate: .bool(true)])
    home[.seconds].write(Self.gift, at: 1, [.note: .string("Blue")])
    try home.sync()
    home[.secondsOther].complete(Self.gift, at: 2)
    try home.sync()
    home[.seconds].delete(Self.gift, at: 3)
    try home.sync()
    #expect(home[.owners].tasks.isEmpty)
    #expect(home[.seconds].tasks[Self.gift]?.deleted == true)
  }

  // Made private, a task leaves the other person's phone, which gets nothing written meanwhile.
  // Made visible again, it arrives whole.
  @Test func aTaskTurnsPrivateAndVisibleAgain() throws {
    var home = Household()
    home[.owners].add(Self.dishes, "Dishes", at: 0)
    home[.owners].add(Self.gift, "Gift", at: 1)
    try home.sync()
    #expect(home[.seconds].open(.owner) == ["Gift", "Dishes"])

    home[.owners].write(Self.gift, at: 2, [.markedPrivate: .bool(true)])
    try home.sync()
    #expect(home[.owners].open(.owner) == ["Gift", "Dishes"])
    #expect(home[.seconds].open(.owner) == ["Dishes"])
    #expect(home[.seconds].tasks[Self.gift] == nil)

    home[.owners].write(Self.gift, at: 3, [.title: .string("Blue scarf")])
    home[.owners].write(Self.gift, at: 4, [.due: .string("2026-12-31")])
    try home.sync()
    #expect(home[.seconds].tasks[Self.gift] == nil)

    home[.owners].write(Self.gift, at: 5, [.markedPrivate: .bool(false)])
    try home.sync()
    #expect(home[.seconds].open(.owner) == ["Blue scarf", "Dishes"])
    #expect(home[.seconds].tasks[Self.gift]?.value(.due) == .string("2026-12-31"))
  }

  // The other person moves a task to their list while its person hides it, whichever comes first. It is on
  // theirs, where both still see it, until its new person hides it.
  @Test(arguments: [(hide: 1, take: 2), (2, 1)])
  func aTaskMovedWhileItIsMadePrivateStaysVisible(minutes: (hide: Int, take: Int)) throws {
    var home = Household()
    home[.owners].add(Self.gift, "Gift", at: 0)
    try home.sync()
    home[.owners].write(Self.gift, at: minutes.hide, [.markedPrivate: .bool(true)])
    home[.seconds].take(Self.gift, at: minutes.take)
    try home.sync()
    for install in Install.allCases { #expect(home[install].open(.second) == ["Gift"]) }

    home[.seconds]
      .write(
        Self.gift,
        at: 3,
        [.markedPrivate: .bool(true), .assignedBy: .id(Person.second.id)]
      )
    try home.sync()
    #expect(home[.owners].tasks.isEmpty)
    #expect(home[.secondsOther].open(.second) == ["Gift"])
  }

  // A task's person hides it as they choose its list again, while the other person moves it to theirs. Whichever
  // comes later stands.
  @Test(arguments: [(hide: 1, take: 2), (2, 1)])
  func aTaskHiddenWithItsListGoesByTheLaterMove(minutes: (hide: Int, take: Int)) throws {
    var home = Household()
    home[.owners].add(Self.gift, "Gift", at: 0)
    try home.sync()
    home[.owners]
      .write(
        Self.gift,
        at: minutes.hide,
        [.list: .id(Person.owner.id), .markedPrivate: .bool(true)]
      )
    home[.seconds].take(Self.gift, at: minutes.take)
    try home.sync()
    let isHiddenLast = minutes.hide > minutes.take
    #expect(home.server[Self.gift]?.isPrivate == isHiddenLast)
    #expect(home.server[Self.gift]?.assigner == nil)
    #expect(home[.owners].open(.owner) == (isHiddenLast ? ["Gift"] : []))
    #expect(home[.seconds].tasks.isEmpty == isHiddenLast)
    #expect(home[.seconds].open(.second) == (isHiddenLast ? [] : ["Gift"]))
  }

  // Assigning a private task shows it to the person it goes to, and it can't be private again, even
  // once assigned back.
  @Test func anAssignedTaskStaysVisible() throws {
    var home = Household()
    home[.owners].add(Self.gift, "Gift", at: 0, [.markedPrivate: .bool(true)])
    try home.sync()
    home[.owners].assign(Self.gift, to: .second, at: 1)
    try home.sync()
    #expect(home[.seconds].open(.second) == ["Gift"])

    home[.seconds].write(Self.gift, at: 2, [.markedPrivate: .bool(true)])
    try home.sync()
    #expect(home[.owners].open(.second) == ["Gift"])

    home[.seconds].assign(Self.gift, to: .owner, at: 3)
    home[.seconds].write(Self.gift, at: 4, [.markedPrivate: .bool(true)])
    try home.sync()
    #expect(home[.owners].open(.owner) == ["Gift"])
    #expect(home[.seconds].open(.owner) == ["Gift"])
  }
}

private func + (
  first: [FieldName: FieldValue],
  second: [FieldName: FieldValue]
) -> [FieldName: FieldValue] { first.merging(second) { $1 } }
