import AppSync
import Foundation
import HoneydoSync
import Testing

// Each row of the design's merge outcomes: phones act while offline, then sync in either order,
// and every phone shows the same outcome. Unless a test says otherwise, the owner has assigned the
// second person the dishes.
struct MergeOutcomeTests {
  private static let orders = [Install.allCases, Install.allCases.reversed()]
  private static let dishes = uuid("7A000000-0000-4000-8000-000000000001")
  private static let plumber = uuid("7A000000-0000-4000-8000-000000000002")
  private static let taxes = uuid("7A000000-0000-4000-8000-000000000003")
  private static let gift = uuid("7A000000-0000-4000-8000-000000000004")

  private static func household() throws -> Household {
    var home = Household()
    home[.owners]
      .assign(
        dishes,
        to: .second,
        at: 0,
        [.title: .string("Dishes"), .due: .integer(time(60)), .notifyWhenDue: .bool(true)]
      )
    try home.sync()
    return home
  }

  // Checks the open and completed tasks that every phone shows on a person's list.
  private static func expect(
    _ home: Household,
    _ person: Person,
    open: [String],
    completed: [String] = [],
    sourceLocation: SourceLocation = #_sourceLocation
  ) {
    for install in Install.allCases {
      let phone = home[install]
      #expect(phone.open(person) == open, "\(install)", sourceLocation: sourceLocation)
      #expect(phone.completed(person) == completed, "\(install)", sourceLocation: sourceLocation)
    }
  }

  @Test(arguments: orders)
  func completedWhileItsAssignerEditsIt(order: [Install]) throws {
    var home = try Self.household()
    home[.seconds].complete(Self.dishes, at: 10)
    home[.owners].write(Self.dishes, at: 20, [.title: .string("Dishes and pans")])
    try home.sync(order)
    Self.expect(home, .second, open: [], completed: ["Dishes and pans"])
  }

  @Test(arguments: orders)
  func completedWhileItsAssignerDeletesIt(order: [Install]) throws {
    var home = try Self.household()
    home[.seconds].complete(Self.dishes, at: 20)
    home[.owners].delete(Self.dishes, at: 10)
    try home.sync(order)
    Self.expect(home, .second, open: [])
    Self.expect(home, .owner, open: [])
  }

  @Test(arguments: orders)
  func deletedWhileItsAssignerEditsIt(order: [Install]) throws {
    var home = try Self.household()
    home[.seconds].delete(Self.dishes, at: 10)
    home[.owners].write(Self.dishes, at: 20, [.title: .string("Dishes and pans")])
    try home.sync(order)
    Self.expect(home, .second, open: [])
  }

  // The edit reaches the task whether it is deleted by then or not.
  @Test(arguments: orders, [(restore: 20, edit: 30), (30, 20)])
  func putBackWhileItsAssignerEditsIt(
    order: [Install],
    minutes: (restore: Int, edit: Int)
  ) throws {
    var home = try Self.household()
    home[.seconds].delete(Self.dishes, at: 10)
    try home.sync([.seconds])
    home[.owners].write(Self.dishes, at: minutes.edit, [.title: .string("Dishes and pans")])
    home[.seconds].restore(Self.dishes, at: minutes.restore)
    try home.sync(order)
    Self.expect(home, .second, open: ["Dishes and pans"])
  }

  @Test(arguments: orders)
  func deletedByBothPeople(order: [Install]) throws {
    var home = try Self.household()
    home[.seconds].delete(Self.dishes, at: 10)
    home[.owners].delete(Self.dishes, at: 20)
    try home.sync(order)
    Self.expect(home, .second, open: [])
    #expect(home.server[Self.dishes]?.deleter == .owner)
    #expect(home.server[Self.dishes]?.fields[.deleted]?.clock.time == time(20))
  }

  // Both had seen it deleted, and the owner puts it back and deletes it again.
  @Test(arguments: orders, [(restore: 20, again: 30, isDeleted: true), (30, 20, false)])
  func putBackWhileItsAssignerDeletesItAgain(
    order: [Install],
    minutes: (restore: Int, again: Int, isDeleted: Bool)
  ) throws {
    var home = try Self.household()
    home[.seconds].delete(Self.dishes, at: 10)
    try home.sync()
    home[.seconds].restore(Self.dishes, at: minutes.restore)
    home[.owners].restore(Self.dishes, at: 11)
    home[.owners].delete(Self.dishes, at: minutes.again)
    try home.sync(order)
    Self.expect(home, .second, open: minutes.isDeleted ? [] : ["Dishes"])
    #expect(home.server[Self.dishes]?.deleter == (minutes.isDeleted ? .owner : nil))
  }

  // Assigning back sets every switch, so an edit to one keeps its value only when it is later.
  @Test(arguments: orders, [(edit: 10, assign: 20, isOn: false), (20, 10, true)])
  func assignedBackWhileItsFirstAssignerEditsIt(
    order: [Install],
    minutes: (edit: Int, assign: Int, isOn: Bool)
  ) throws {
    var home = try Self.household()
    home[.owners]
      .write(
        Self.dishes,
        at: minutes.edit,
        [.title: .string("Dishes and pans"), .notifyWhenDone: .bool(true)]
      )
    home[.seconds].assign(Self.dishes, to: .owner, at: minutes.assign)
    try home.sync(order)
    Self.expect(home, .owner, open: ["Dishes and pans"])
    Self.expect(home, .second, open: [])
    let task = home.server[Self.dishes]
    #expect(task?.id(.assignedBy) == Person.second.id)
    #expect(task?.bool(.notifyWhenDone) == minutes.isOn)
    #expect(task?.bool(.notifyWhenDue) == false)
  }

  @Test(arguments: orders)
  func assignedBackWhileItsFirstAssignerDeletesIt(order: [Install]) throws {
    var home = try Self.household()
    home[.seconds].assign(Self.dishes, to: .owner, at: 20)
    home[.owners].delete(Self.dishes, at: 10)
    try home.sync(order)
    Self.expect(home, .owner, open: [])
    Self.expect(home, .second, open: [])
  }

  @Test(arguments: orders)
  func completedOnOnePhoneAndAssignedBackOnAnother(order: [Install]) throws {
    var home = try Self.household()
    home[.seconds].complete(Self.dishes, at: 10)
    home[.secondsOther].assign(Self.dishes, to: .owner, at: 20)
    try home.sync(order)
    Self.expect(home, .owner, open: [], completed: ["Dishes"])
    Self.expect(home, .second, open: [])
  }

  // A new due time ends a snooze, unless the snooze was the later edit.
  @Test(arguments: orders, [(snooze: 10, move: 20, repeats: false), (20, 10, true)])
  func snoozedWhileItsAssignerChangesWhenItIsDue(
    order: [Install],
    minutes: (snooze: Int, move: Int, repeats: Bool)
  ) throws {
    var home = try Self.household()
    home[.seconds].write(Self.dishes, at: minutes.snooze, [.snoozedUntil: .integer(time(80))])
    home[.owners]
      .write(
        Self.dishes,
        at: minutes.move,
        [.due: .integer(time(120)), .snoozedUntil: .null]
      )
    try home.sync(order)
    let task = home.server[Self.dishes]
    #expect(task?.integer(.due) == time(120))
    #expect(task?.integer(.snoozedUntil) == (minutes.repeats ? time(80) : nil))
  }

  @Test(arguments: orders)
  func markedDoneWhileItsAssignerMovesTheDueTime(order: [Install]) throws {
    var home = try Self.household()
    home[.seconds].complete(Self.dishes, at: 10)
    home[.owners]
      .write(
        Self.dishes,
        at: 20,
        [.due: .integer(time(120)), .snoozedUntil: .null]
      )
    try home.sync(order)
    Self.expect(home, .second, open: [], completed: ["Dishes"])
    #expect(home.server[Self.dishes]?.integer(.due) == time(120))
  }

  // A turn's own day goes with the date it was moved to, and not with another phone's later date. That
  // phone's build, like an older one, says nothing of the day.
  @Test(arguments: orders, [(move: 10, done: 20), (20, 10)])
  func aTurnMovedWhileItIsCheckedOff(order: [Install], minutes: (move: Int, done: Int)) throws {
    let (tuesday, monday) = (Day("2026-12-29"), Day("2026-12-28"))
    let next = Day("2027-01-05").map(Due.day)
    let rule = RepeatRule(every: 1, .schedule(.week([3]), missed: .keep), zone: "UTC")
    var home = Household()
    home[.owners]
      .assign(
        Self.dishes,
        to: .second,
        at: 0,
        [
          .title: .string("Dishes"), .due: .string("2026-12-29"), .repeats: rule.value,
        ]
      )
    try home.sync()
    let moved = Turn(due: monday.map(Due.day), movedFrom: tuesday)
    home[.owners]
      .write(
        Self.dishes,
        at: minutes.move,
        moved.values.filter { $0.value != .null }
      )
    home[.seconds].write(Self.dishes, at: minutes.done, [.due: .string("2027-01-05")])
    try home.sync(order)
    let isMovedLater = minutes.move > minutes.done
    #expect(home.server[Self.dishes]?.writtenTurn == (isMovedLater ? moved : Turn(due: next)))
  }

  // A start that one phone changes on its own is for later turns too, though another moves the turn's
  // date meanwhile, with a start for that turn alone. The later of the two starts is this turn's.
  @Test(arguments: orders, [(move: 10, start: 20), (20, 10)])
  func aTurnMovedWhileItsStartChanges(order: [Install], minutes: (move: Int, start: Int)) throws {
    let rule = RepeatRule(every: 1, .schedule(.week([3]), missed: .keep), zone: "UTC")
    var home = Household()
    home[.owners]
      .assign(
        Self.dishes,
        to: .second,
        at: 0,
        [
          .title: .string("Dishes"), .start: .string("2026-12-27"), .due: .string("2026-12-29"),
          .repeats: rule.value,
        ]
      )
    try home.sync()
    home[.owners]
      .write(
        Self.dishes,
        at: minutes.move,
        [
          .start: .string("2026-12-25"), .due: .string("2026-12-28"),
          .movedFrom: .string("2026-12-29"), .usual: .object(["start": .string("2026-12-27")]),
        ]
      )
    home[.seconds].write(Self.dishes, at: minutes.start, [.start: .string("2026-12-26")])
    try home.sync(order)
    let turn = try #require(home.server[Self.dishes]?.writtenTurn)
    let isMovedLater = minutes.move > minutes.start
    #expect(turn.start?.value == .string(isMovedLater ? "2026-12-25" : "2026-12-26"))
    #expect(
      rule.usual(of: turn).start?.value == .string(isMovedLater ? "2026-12-27" : "2026-12-26")
    )
    #expect(rule.usual(of: turn).due?.value == .string("2026-12-29"))
  }

  @Test(arguments: orders, [FieldName.completedAt, .snoozedUntil])
  func markedDoneOrSnoozedAfterItWasDeleted(order: [Install], field: FieldName) throws {
    var home = try Self.household()
    home[.owners].delete(Self.dishes, at: 10)
    try home.sync([.owners])
    home[.seconds].write(Self.dishes, at: 20, [field: .integer(time(80))])
    try home.sync(order)
    Self.expect(home, .second, open: [])
  }

  // The phone knows the task only from its notification, so it writes that field alone, and shows
  // the task once a pull brings the rest.
  @Test(arguments: [FieldName.completedAt, .snoozedUntil])
  func markedDoneOrSnoozedBeforeThePhoneHasPulledIt(field: FieldName) throws {
    var home = Household()
    home[.owners].assign(Self.dishes, to: .second, at: 0, [.title: .string("Dishes")])
    try home.sync([.owners])
    home[.seconds].write(Self.dishes, at: 10, [field: .integer(time(80))])
    #expect(home[.seconds].open(.second).isEmpty)
    #expect(home[.seconds].completed(.second).isEmpty)
    try home.sync()
    let isDone = field == .completedAt
    Self.expect(
      home,
      .second,
      open: isDone ? [] : ["Dishes"],
      completed: isDone ? ["Dishes"] : []
    )
    #expect(home.server[Self.dishes]?.integer(field) == time(80))
  }

  @Test(arguments: orders, [(hide: 10, assign: 20), (20, 10)])
  func madePrivateOnOnePhoneAndAssignedOnAnother(
    order: [Install],
    minutes: (hide: Int, assign: Int)
  ) throws {
    var home = Household()
    home[.seconds].add(Self.gift, "Gift", at: 0)
    try home.sync()
    home[.seconds].write(Self.gift, at: minutes.hide, [.markedPrivate: .bool(true)])
    home[.secondsOther].assign(Self.gift, to: .owner, at: minutes.assign)
    try home.sync(order)
    Self.expect(home, .owner, open: ["Gift"])
    Self.expect(home, .second, open: [])
    #expect(home.server[Self.gift]?.isPrivate == false)
  }

  // The second person drags the taxes on top while the owner assigns them the plumber. Whichever
  // came later is higher.
  @Test(
    arguments: orders,
    [
      (drag: 10, assign: 20, list: ["Plumber", "Taxes", "Dishes"]),
      (20, 10, ["Taxes", "Plumber", "Dishes"]),
    ]
  )
  func draggedWhileTheOtherPersonAssigns(
    order: [Install],
    outcome: (drag: Int, assign: Int, list: [String])
  ) throws {
    var home = try Self.household()
    home[.seconds].add(Self.taxes, "Taxes", at: -10)
    try home.sync()
    Self.expect(home, .second, open: ["Dishes", "Taxes"])
    home[.seconds].write(Self.taxes, at: outcome.drag, [.position: onTop(at: outcome.drag)])
    home[.owners]
      .assign(
        Self.plumber,
        to: .second,
        at: outcome.assign,
        [.title: .string("Plumber")]
      )
    try home.sync(order)
    Self.expect(home, .second, open: outcome.list)
  }

  // Sorting puts the taxes, due sooner, and then the dishes above the gift, which has no due date.
  // The plumber lands above both or right below them.
  @Test(
    arguments: orders,
    [
      (sort: 10, assign: 20, list: ["Plumber", "Taxes", "Dishes", "Gift"]),
      (20, 10, ["Taxes", "Dishes", "Plumber", "Gift"]),
    ]
  )
  func sortedWhileTheOtherPersonAssigns(
    order: [Install],
    outcome: (sort: Int, assign: Int, list: [String])
  ) throws {
    var home = try Self.listToSort()
    Self.sort(&home[.seconds], at: outcome.sort)
    home[.owners]
      .assign(
        Self.plumber,
        to: .second,
        at: outcome.assign,
        [.title: .string("Plumber")]
      )
    try home.sync(order)
    Self.expect(home, .second, open: outcome.list)
  }

  @Test(
    arguments: orders,
    [
      (toTop: 20, toBottom: 10, list: ["Dishes", "Gift", "Taxes"]),
      (10, 20, ["Gift", "Taxes", "Dishes"]),
    ]
  )
  func oneTaskDraggedOnTwoPhones(
    order: [Install],
    outcome: (toTop: Int, toBottom: Int, list: [String])
  ) throws {
    var home = try Self.listToSort()
    home[.seconds].write(Self.dishes, at: outcome.toTop, [.position: onTop(at: outcome.toTop)])
    home[.secondsOther].write(Self.dishes, at: outcome.toBottom, [.position: .string("05")])
    try home.sync(order)
    Self.expect(home, .second, open: outcome.list)
  }

  @Test(
    arguments: orders,
    [
      (sort: 10, drag: 20, list: ["Taxes", "Gift", "Dishes"]),
      (20, 10, ["Taxes", "Dishes", "Gift"]),
    ]
  )
  func sortedOnOnePhoneAndATaskDraggedOnAnother(
    order: [Install],
    outcome: (sort: Int, drag: Int, list: [String])
  ) throws {
    var home = try Self.listToSort()
    Self.sort(&home[.seconds], at: outcome.sort)
    home[.secondsOther].write(Self.dishes, at: outcome.drag, [.position: .string("05")])
    try home.sync(order)
    Self.expect(home, .second, open: outcome.list)
  }

  // The second person's list with the gift on top, then the dishes, and the taxes, which are due
  // first.
  private static func listToSort() throws -> Household {
    var home = try household()
    home[.seconds].add(taxes, "Taxes", at: -10, [.due: .integer(time(30))])
    home[.seconds].add(gift, "Gift", at: 5)
    try home.sync()
    expect(home, .second, open: ["Gift", "Dishes", "Taxes"])
    return home
  }

  // Puts the tasks with due dates on top, soonest first, in one action.
  private static func sort(_ phone: inout Phone, at minute: Int) {
    phone.write(taxes, at: minute, [.position: onTop(at: minute, 500_002)])
    phone.write(dishes, at: minute, [.position: onTop(at: minute, 500_001)])
  }
}
