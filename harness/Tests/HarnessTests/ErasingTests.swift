import AppSync
import AppSyncHarness
import AppSyncPhone
import AppSyncServer
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

private let day = 24 * 3600
private let zone = "America/Los_Angeles"

// What becomes of a task, and of all that hangs on it, once someone permanently deletes it.
@Suite(.timeLimit(.minutes(5)))
struct ErasingTests {
  enum Kind: CaseIterable { case own, assigned, hidden, repeating, withPhoto }

  // Whichever person does it. The server keeps nothing of it to send, nor its photo.
  @Test(arguments: Kind.allCases)
  func aTaskIsGoneFromBothPhonesAndTheServer(kind: Kind) async throws {
    let photo = kind == .withPhoto ? try await samplePhoto() : nil
    try await withPhones { server, ann, ben, other in
      switch kind {
      case .own: try ann.add("Shelf", to: .owner)
      case .assigned: try ann.add("Shelf", to: .second)
      case .hidden: try ben.add("Shelf", to: .second, isPrivate: true)
      case .withPhoto: try ben.add("Shelf", to: .second, photo: photo)
      case .repeating:
        try ben.add("Shelf", to: .second, due: Due(at: minute(60))) {
          $0.repeats = RepeatRule(every: 1, .done(.day), zone: zone)
        }
        try ben.complete("Shelf")
      }
      #expect(try await server.settle(ann, ben, other) == [])
      let (deleter, eraser) = kind == .hidden ? (ben, other) : (ann, ben)
      deleter.time.set(10)
      try deleter.delete("Shelf")
      #expect(try await server.settle(deleter, eraser, ann, other) == [])
      if let photo { #expect(try await ann.answer(for: photo) == 200) }

      eraser.time.set(20)
      try eraser.erase("Shelf")
      #expect(try eraser.records().isEmpty)
      #expect(try await server.settle(eraser, ann, ben, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.records().isEmpty && phone.photos().isEmpty)
        #expect(try await server.feed(of: phone).records.isEmpty)
      }
      if let photo { #expect(try await ann.answer(for: photo) == 404) }
    }
  }

  // Ann's phone does it all without a connection, for a task that the server never heard of, and for one that both
  // phones have.
  @Test(arguments: [false, true])
  func aTaskDeletedOfflineIsGoneOnceThePhoneSyncs(isKnown: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      if isKnown {
        try ann.add("Shelf", to: .second)
        #expect(try await server.settle(ann, ben, other) == [])
      }
      ann.link.goOffline()
      if !isKnown { try ann.add("Shelf", to: .second) }
      ann.time.set(10)
      try ann.delete("Shelf")
      try ann.erase("Shelf")
      #expect(await ann.sync() == .offline)
      #expect(try ann.records().isEmpty)
      ann.link.reconnect()
      #expect(try await server.settle(ann, ben, other) == [])
      for phone in [ann, ben, other] { #expect(try phone.records().isEmpty) }
    }
  }

  enum Meanwhile { case putBack, edited }

  // Ben puts the task back, or edits it, while Ann permanently deletes it. A put back that the server hears of
  // first keeps it, also for Ann. Anything later is dropped, and his phone loses it too.
  @Test(
    arguments: [(.putBack, true), (.putBack, false), (.edited, true), (.edited, false)]
      as [(Meanwhile, Bool)]
  )
  func theServerGoesByWhatItHearsOfFirst(meanwhile: Meanwhile, isBenFirst: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try ann.add("Shelf", to: .second)
      #expect(try await server.settle(ann, ben, other) == [])
      ann.time.set(10)
      if meanwhile == .edited {
        ben.time.set(20)
        try ben.edit("Shelf") { $0.note = "The oak one" }
      }
      try ann.delete("Shelf")
      if meanwhile == .putBack {
        #expect(try await server.settle(ann, ben, other) == [])
        ben.time.set(20)
        try ben.restore("Shelf")
      }
      ann.time.set(30)
      try ann.erase("Shelf")
      let order = isBenFirst ? [ben, ann, other] : [ann, ben, other]
      #expect(try await server.settle(order[0], order[1], order[2]) == [])
      let isKept = meanwhile == .putBack && isBenFirst
      for phone in [ann, ben, other] {
        #expect(try phone.open(.second) == (isKept ? ["Shelf"] : []))
        #expect(try phone.records().count == (isKept ? 1 : 0))
      }
    }
  }

  // The tasks that went with it do again, and those that were moved out or deleted before stay.
  @Test(arguments: [false, true])
  func aProjectGoesWithTheTasksDeletedAlongWithIt(isOffline: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try ann.addProject("Trip", "Book", "Pack", "Tent", "Maps")
      #expect(try await server.settle(ann, ben, other) == [])
      if isOffline { ben.link.goOffline() }
      ben.time.set(10)
      try ben.edit("Tent") { $0.project = nil }
      try ben.delete("Maps")
      ben.time.set(20)
      try ben.delete("Trip")
      #expect(try ben.erasure("Trip") == "Its 2 tasks go with it. Neither of you can put it back.")
      try ben.erase("Trip")
      ben.link.reconnect()
      #expect(try await server.settle(ben, ann, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.open(.second) == ["Tent"])
        #expect(try phone.deleted(.second) == ["Maps"])
        #expect(try phone.titles() == ["Maps", "Tent"])
      }
      try ann.restore("Maps")
      #expect(try await server.settle(ann, ben, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.open(.second).sorted() == ["Maps", "Tent"])
      }
    }
  }

  // Someone adds a task to the project while Ann deletes that, before the phone that permanently deletes it has
  // heard or after. It stays, on its own list, on both people's phones.
  @Test(
    arguments: [(false, false), (false, true), (true, false), (true, true)] as [(Bool, Bool)]
  )
  func aTaskAddedMeanwhileStaysOnBothPhones(isHeard: Bool, isAssigned: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addProject("Trip", "Book")
      #expect(try await server.settle(ben, ann, other) == [])
      let (deleter, adder) = isAssigned ? (other, ann) : (ann, ben)
      deleter.time.set(10)
      try deleter.delete("Trip")
      adder.time.set(20)
      try adder.addTask("Tent", in: "Trip")
      if isHeard { #expect(try await server.settle(adder, deleter, ann, other) == []) }
      deleter.time.set(30)
      try deleter.erase("Trip")
      #expect(await deleter.sync() == .synced)
      // Ben's phone takes it out of the project if nothing has.
      for phone in [adder, ben, deleter] { #expect(await phone.sync() == .synced) }
      #expect(try await server.settle(ben, ann, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.open(.second) == ["Tent"])
        #expect(try phone.titles() == ["Tent"])
        #expect(try phone.records().allSatisfy { $0.projectID == nil })
      }
    }
  }

  // Ben put the project back, added a task, and deleted it again. Ann, who hadn't heard, didn't mean that one,
  // which nothing would show without the project.
  @Test func aProjectDeletedAgainWithAnotherTaskStays() async throws {
    try await withPhones { server, ann, ben, other in
      try ann.addProject("Trip", "Book")
      ann.time.set(10)
      try ann.delete("Trip")
      #expect(try await server.settle(ann, ben, other) == [])
      ben.time.set(20)
      try ben.restore("Trip")
      try ben.addTask("Tent", in: "Trip")
      try ben.delete("Trip")
      #expect(await ben.sync() == .synced)
      ann.time.set(30)
      try ann.erase("Trip")
      #expect(try await server.settle(ann, ben, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.deleted(.second) == ["Trip"])
        #expect(try phone.open(.second).isEmpty)
      }
      try ann.erase("Trip")
      #expect(try await server.settle(ann, ben, other) == [])
      for phone in [ann, ben, other] { #expect(try phone.records().isEmpty) }
    }
  }

  // The project's history leaves it and its items out, even once Ben, who hadn't heard, finishes another turn
  // with it, and keeps the rest.
  @Test func theHistoryOfARepeatingProjectLeavesItOut() async throws {
    try await withPhones { server, ann, ben, other in
      try ann.addProject(
        "Chores",
        "Dust",
        repeats: RepeatRule(every: 1, .schedule(.any, missed: .move), zone: zone)
      )
      try ann.addTask("Mop", in: "Chores", "Bucket")
      try ann.complete("Mop")
      ann.time.set(10)
      try ann.complete("Chores")
      #expect(try await server.settle(ann, ben, other) == [])
      #expect(try ben.pastTurns("Chores") == [["Dust", "Mop *", "Bucket"]])

      let mop = try ben.task("Mop").id
      ben.time.set(day + 10)
      try ben.complete("Dust")
      try ben.complete("Mop")
      try ben.complete("Chores")
      ann.time.set(day + 5)
      try ann.delete("Mop")
      try ann.erase("Mop")
      #expect(try ann.pastTurns("Chores") == [["Dust"]])
      #expect(try await server.settle(ann, ben, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.pastTurns("Chores") == [["Dust *"], ["Dust"]])
        #expect(try phone.titles() == ["Chores", "Dust"])
      }
      // The next one to write the history leaves nothing of it there either.
      other.time.set(2 * day + 10)
      try other.complete("Chores")
      #expect(try await server.settle(other, ann, ben) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.pastTurns("Chores") == [["Dust"], ["Dust *"], ["Dust"]])
        let chores = try #require(try phone.records().first { $0.string(.title) == "Chores" })
        #expect(try #require(chores.itemHistory).contains(mop) == false)
        #expect(!"\(chores.value(.itemHistory))".contains("Bucket"))
      }
    }
  }

  // Ben has just moved the task into a repeating project and finished a turn with it, which Ann, who permanently
  // deletes it, hears of only then. That history leaves it and its items out too, whoever syncs first.
  @Test(
    arguments: [(false, false), (false, true), (true, false), (true, true)] as [(Bool, Bool)]
  )
  func aHistoryHeardOfLaterLeavesItOut(isBenFirst: Bool, wasInAProject: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      let daily = RepeatRule(every: 1, .done(.day), zone: zone)
      try ben.addProject("Weekly", "Dust", repeats: daily)
      try ben.addProject("Chores")
      try ben.addTask("Mop", in: "Chores", "Bucket")
      if !wasInAProject { try ben.edit("Mop") { $0.project = nil } }
      #expect(try await server.settle(ben, ann, other) == [])
      ann.time.set(10)
      try ann.delete("Mop")
      try ann.erase("Mop")
      ben.time.set(20)
      let weekly = try ben.task("Weekly").id
      try ben.edit("Mop") { $0.project = weekly }
      try ben.complete("Mop")
      try ben.complete("Weekly")
      #expect(try ben.pastTurns("Weekly") == [["Dust", "Mop *", "Bucket"]])

      for phone in isBenFirst ? [ben, ann] : [ann, ben, ann] {
        #expect(await phone.sync() == .synced)
      }
      #expect(try await server.settle(ann, ben, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.pastTurns("Weekly") == [["Dust"]])
        #expect(try phone.titles() == ["Chores", "Dust", "Weekly"])
        let weekly = try #require(try phone.record(.task, weekly))
        #expect(!"\(weekly.value(.itemHistory))".contains("Bucket"))
      }
    }
  }

  // The server heard of Ben's put back before Ann permanently deleted the task, so it is in the project still. The
  // turns from then on list it, also once it moves out, and so do those of the next project that it is in, even once
  // Ben hides it from Ann.
  @Test func theHistoryListsATaskThatTheServerKept() async throws {
    try await withPhones { server, ann, ben, other in
      let daily = RepeatRule(every: 1, .done(.day), zone: zone)
      try ben.addProject("Chores", "Dust", "Mop", repeats: daily)
      try ben.addProject("Weekly", repeats: daily)
      #expect(try await server.settle(ben, ann, other) == [])
      ann.time.set(10)
      try ann.delete("Mop")
      #expect(try await server.settle(ann, ben, other) == [])
      ben.time.set(20)
      try ben.restore("Mop")
      #expect(await ben.sync() == .synced)
      ann.time.set(30)
      try ann.erase("Mop")
      #expect(try await server.settle(ann, ben, other) == [])
      ann.time.set(40)
      try ann.complete("Mop")
      try ann.complete("Chores")
      #expect(try await server.settle(ann, ben, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.pastTurns("Chores") == [["Dust", "Mop *"]])
      }
      ben.time.set(50)
      let weekly = try ben.task("Weekly").id
      try ben.edit("Mop") { $0.project = weekly }
      try ben.complete("Mop")
      try ben.complete("Weekly")
      #expect(try await server.settle(ben, ann, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.pastTurns("Chores") == [["Dust", "Mop *"]])
      }
      ben.time.set(60)
      try ben.edit("Mop") { ($0.project, $0.isPrivate) = (nil, true) }
      #expect(try await server.settle(ben, ann, other) == [])
      #expect(try ann.titles() == ["Chores", "Dust", "Weekly"])
      for phone in [ann, ben, other] { #expect(try phone.pastTurns("Weekly") == [["Mop *"]]) }
    }
  }

  // Ben only dusts in one turn, and his phone writes that as he begins the next, while Ann, who hasn't heard, permanently
  // deletes the other tasks. The turn stays, whoever syncs first.
  @Test(arguments: [false, true])
  func aTurnThatMadeWayMeanwhileStaysInTheHistory(isBenFirst: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try ann.addProject(
        "Chores",
        "Dust",
        "Mop",
        "Sweep",
        repeats: RepeatRule(every: 1, .schedule(.any, missed: .move), zone: zone)
      )
      ann.time.set(10)
      try ann.complete("Chores")
      #expect(try await server.settle(ann, ben, other) == [])
      for days in 1...2 {
        ben.time.set(days * day + 10)
        try ben.complete("Dust")
      }
      ann.time.set(2 * day + 5)
      for title in ["Mop", "Sweep"] {
        try ann.delete(title)
        try ann.erase(title)
      }
      let order = isBenFirst ? [ben, ann, other] : [ann, ben, other]
      #expect(try await server.settle(order[0], order[1], order[2]) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.pastTurns("Chores") == [["Dust *"], ["Dust"]])
        #expect(try phone.titles() == ["Chores", "Dust"])
      }
    }
  }

  // The completed entries that were deleted together go together. The task still comes again, though none of its
  // entries is left.
  @Test func theOtherTimesThatATaskWasDoneGoWithIt() async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addTurns("Trash", "Bins")
      for (turn, title) in ["Trash", "Bins", "Trash", "Bins", "Trash"].enumerated() {
        ben.time.set(4 * (turn + 1) * day)
        try ben.complete(title)
      }
      #expect(try await server.settle(ben, ann, other) == [])
      ann.time.set(20 * day + 10)
      try ann.household.delete(#require(try ann.list(of: .second).completed.first).id)
      #expect(try await server.settle(ann, ben, other) == [])
      ben.time.set(20 * day + 20)
      #expect(
        try ben.erasure("Trash")
          == "The other 2 times it was done go with it. Neither of you can put it back."
      )
      try ben.erase("Trash")
      #expect(try await server.settle(ben, ann, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.upcoming(.second) == ["Bins"] && phone.completed(.second) == ["Bins"])
        #expect(try phone.deleted(.second).isEmpty)
        #expect(
          try phone.records().filter { $0.string(.title) == "Trash" }.map(\.type) == [.template]
        )
      }
      ben.time.set(24 * day)
      try ben.complete("Bins")
      #expect(try await server.settle(ben, ann, other) == [])
      for phone in [ann, ben, other] { #expect(try phone.upcoming(.second) == ["Trash"]) }
    }
  }

  // The entry that a skipped one made way for goes on.
  @Test func aSkippedEntryGoesAlone() async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addTurns("Trash", "Bins")
      ben.time.set(10)
      try ben.skip("Trash")
      #expect(try await server.settle(ben, ann, other) == [])
      ann.time.set(20)
      try ann.erase("Trash")
      #expect(try await server.settle(ann, ben, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.upcoming(.second) == ["Bins"] && phone.deleted(.second).isEmpty)
      }
      ben.time.set(4 * day)
      try ben.complete("Bins")
      #expect(try await server.settle(ben, ann, other) == [])
      for phone in [ann, ben, other] { #expect(try phone.upcoming(.second) == ["Trash"]) }
    }
  }

  struct PutBack: CustomTestStringConvertible {
    let wasSkipped: Bool
    let isDoneAgain: Bool
    let isBenFirst: Bool

    static let all = [false, true]
      .flatMap { wasSkipped in
        [false, true]
          .flatMap { isDoneAgain in
            [false, true]
              .map {
                PutBack(wasSkipped: wasSkipped, isDoneAgain: isDoneAgain, isBenFirst: $0)
              }
          }
      }

    var testDescription: String {
      "\(wasSkipped ? "skipped" : "done")\(isDoneAgain ? ", done again" : ""), "
        + "\(isBenFirst ? "Ben" : "Ann") first"
    }
  }

  // Ben puts the trash back without a connection, which takes back the bins that it had scheduled, while Ann, who
  // hasn't heard, permanently deletes it. The bins come once all the same, whoever syncs first, unless the server
  // kept the trash.
  @Test(arguments: PutBack.all)
  func whatAnErasedEntryScheduledStays(putBack: PutBack) async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addTurns("Trash", "Bins")
      let trash = try ben.task("Trash").id
      ben.time.set(10)
      if putBack.wasSkipped { try ben.skip("Trash") } else { try ben.complete("Trash") }
      #expect(try await server.settle(ben, ann, other) == [])
      ben.time.set(20)
      if putBack.wasSkipped {
        try ben.restore("Trash")
      } else {
        try ben.household.setCompleted(trash, false)
      }
      #expect(try ben.upcoming(.second).isEmpty)
      ben.time.set(25)
      if putBack.isDoneAgain { try ben.complete("Trash") }
      ann.time.set(30)
      if !putBack.wasSkipped { try ann.household.delete(trash) }
      try ann.erase("Trash")
      try await converge(putBack.isBenFirst ? [ben, ann, other] : [ann, ben, other], on: server)
      // The server lets nobody erase what someone put back first, but Ann deleted the one that was done after that.
      let isKept = putBack.wasSkipped && putBack.isBenFirst
      for phone in [ann, ben, other] {
        #expect(try phone.upcoming(.second) == (isKept && !putBack.isDoneAgain ? [] : ["Bins"]))
        #expect(try phone.open(.second) == (isKept && !putBack.isDoneAgain ? ["Trash"] : []))
        #expect(try phone.completed(.second) == (isKept && putBack.isDoneAgain ? ["Trash"] : []))
        #expect(try phone.deleted(.second).isEmpty)
      }
    }
  }

  // The server has heard that Ben put the trash back, so Ann's phone, which permanently deletes it, brings the bins
  // back. He does the trash again before he hears of either, which makes bins too, and may put it back once more.
  @Test(arguments: [false, true])
  func anErasedEntryDoneAgainSchedulesOnce(isBackAgain: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addTurns("Trash", "Bins")
      let trash = try ben.task("Trash").id
      ben.time.set(10)
      try ben.complete("Trash")
      #expect(try await server.settle(ben, ann, other) == [])
      ben.time.set(20)
      try ben.household.setCompleted(trash, false)
      #expect(await ben.sync() == .synced)
      ann.time.set(30)
      try ann.household.delete(trash)
      try ann.erase("Trash")
      for _ in 1...2 { #expect(await ann.sync() == .synced) }
      #expect(try ann.upcoming(.second) == ["Bins"])
      ben.time.set(40)
      try ben.complete("Trash")
      ben.time.set(50)
      if isBackAgain { try ben.household.setCompleted(trash, false) }
      try await converge([ben, ann, other], on: server)
      for phone in [ann, ben, other] {
        #expect(try phone.upcoming(.second) == ["Bins"])
        #expect(try phone.open(.second).isEmpty && phone.deleted(.second).isEmpty)
      }
    }
  }

  // As above, but Ann's phone has yet to send that the bins are back, so his hears of it only after it has settled.
  @Test func anErasedEntryDoneAgainSchedulesOnceThoughHeardLate() async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addTurns("Trash", "Bins")
      let trash = try ben.task("Trash").id
      ben.time.set(10)
      try ben.complete("Trash")
      #expect(try await server.settle(ben, ann, other) == [])
      ben.time.set(20)
      try ben.household.setCompleted(trash, false)
      #expect(await ben.sync() == .synced)
      ann.time.set(30)
      try ann.household.delete(trash)
      try ann.erase("Trash")
      ben.time.set(40)
      try ben.complete("Trash")
      for phone in [ann, ben] { #expect(await phone.sync() == .synced) }
      try await converge([ann, ben, other], on: server)
      for phone in [ann, ben, other] {
        #expect(try phone.upcoming(.second) == ["Bins"] && phone.open(.second).isEmpty)
      }
    }
  }

  // The routine goes on from the bins that checking off the trash made first, as Ann skips them, or Ben had changed
  // them. So no other bins come, though he puts the trash back and does it again, and may put that back too.
  @Test(arguments: [false, true])
  func anEntryThatWentOnIsTheOnlyOne(isSkipped: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addTurns("Trash", "Bins")
      let trash = try ben.task("Trash").id
      ben.time.set(10)
      try ben.complete("Trash")
      if !isSkipped { try ben.edit("Bins") { $0.note = "The blue one" } }
      #expect(try await server.settle(ben, ann, other) == [])
      ann.time.set(20)
      try ann.household.delete(trash)
      try ann.erase("Trash")
      for (time, isDone) in [(30, false), (40, true), (50, false)].prefix(isSkipped ? 2 : 3) {
        ben.time.set(time)
        try ben.household.setCompleted(trash, isDone)
      }
      ann.time.set(60)
      if isSkipped { try ann.skip("Bins") }
      try await converge([ann, ben, other], on: server)
      for phone in [ann, ben, other] {
        #expect(try phone.upcoming(.second) == [isSkipped ? "Trash" : "Bins"])
        #expect(try phone.open(.second).isEmpty)
      }
    }
  }

  // As above, but the trash schedules a project, whose own record doesn't tell that Ann checked off a task of it.
  @Test func aProjectThatWentOnIsTheOnlyOne() async throws {
    try await withPhones { server, ann, ben, other in
      let (trash, entry) = try ben.makeKitchen()
      #expect(try await server.settle(ben, ann, other) == [])
      ann.time.set(20)
      try ann.household.delete(trash)
      try ann.erase("Trash")
      try ann.household.setCompleted(#require(entry.tasks.first).id, true)
      for (time, isDone) in [(30, false), (40, true)] {
        ben.time.set(time)
        try ben.household.setCompleted(trash, isDone)
      }
      try await converge([ann, ben, other], on: server)
      for phone in [ann, ben, other] {
        #expect(try phone.list(of: .second).upcoming.map(\.id) == [entry.id])
        #expect(try phone.open(.second).isEmpty)
      }
    }
  }

  // Both phones miss the bins at once, and each brings back those that it last knew of, before it hears of the other's.
  @Test func bothPhonesBringBackOneEntry() async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addTurns("Trash", "Bins")
      let trash = try ben.task("Trash").id
      ben.time.set(10)
      try ben.complete("Trash")
      #expect(try await server.settle(ben, ann, other) == [])
      ben.time.set(20)
      try ben.household.setCompleted(trash, false)
      #expect(await ben.sync() == .synced)
      ann.time.set(30)
      try ann.household.delete(trash)
      try ann.erase("Trash")
      ben.time.set(40)
      try ben.complete("Trash")
      ben.time.set(50)
      try ben.household.setCompleted(trash, false)
      for phone in [ann, ben] { #expect(await phone.sync() == .synced) }
      for phone in [ann, ben] { #expect(try phone.upcoming(.second) == ["Bins"]) }
      try await converge([ann, ben, other], on: server)
      for phone in [ann, ben, other] {
        #expect(try phone.upcoming(.second) == ["Bins"] && phone.open(.second).isEmpty)
      }
    }
  }

  // Ann does the trash and puts it back, not having heard that Ben hid it and the bins. Her phone loses the trash as
  // it does one that is gone, but he still has it to do, so the bins that she took back stay away.
  @Test(arguments: [false, true])
  func aHiddenEntryIsNotGone(isDoneKnown: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addTurns("Trash", "Bins")
      let trash = try ben.task("Trash").id
      #expect(try await server.settle(ben, ann, other) == [])
      ann.time.set(10)
      try ann.complete("Trash")
      if isDoneKnown { #expect(await ann.sync() == .synced) }
      ben.time.set(15)
      try ben.edit("Trash") { $0.isPrivate = true }
      #expect(await ben.sync() == .synced)
      ann.time.set(20)
      try ann.household.setCompleted(trash, false)
      try await converge([ann, ben, other], on: server)
      #expect(try ann.titles().isEmpty)
      for phone in [ben, other] {
        #expect(try phone.open(.second) == ["Trash"] && phone.upcoming(.second).isEmpty)
      }
    }
  }

  // Someone puts the trash back and then deletes it for good, which ends its turns with the bins: Ben by himself before
  // his phone syncs, or Ann once she has heard that he put it back.
  @Test(arguments: [false, true])
  func turnsThatSomeoneEndedStayEnded(byAnn: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addTurns("Trash", "Bins")
      let trash = try ben.task("Trash").id
      ben.time.set(10)
      try ben.complete("Trash")
      #expect(try await server.settle(ben, ann, other) == [])
      ben.time.set(20)
      try ben.household.setCompleted(trash, false)
      if byAnn { #expect(try await server.settle(ben, ann, other) == []) }
      let ender = byAnn ? ann : ben
      ender.time.set(30)
      try ender.delete("Trash")
      try ender.erase("Trash")
      try await converge([ender, byAnn ? ben : ann, other], on: server)
      for phone in [ann, ben, other] {
        #expect(try phone.open(.second).isEmpty && phone.upcoming(.second).isEmpty)
      }
    }
  }

  // Ann skips the trash, or does and deletes it, without having heard that Ben did it and put it back, so the bins
  // are owed when she permanently deletes it.
  @Test(arguments: [false, true])
  func anErasedEntryStillMakesWhatItOwes(isSkipped: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addTurns("Trash", "Bins")
      let trash = try ben.task("Trash").id
      #expect(try await server.settle(ben, ann, other) == [])
      ben.time.set(10)
      try ben.complete("Trash")
      ben.time.set(20)
      try ben.household.setCompleted(trash, false)
      #expect(await ben.sync() == .synced)
      ann.time.set(30)
      if isSkipped { try ann.skip("Trash") } else { try ann.complete("Trash") }
      #expect(await ann.sync() == .synced)
      #expect(try ann.upcoming(.second).isEmpty)
      ann.time.set(40)
      if !isSkipped { try ann.household.delete(trash) }
      try ann.erase("Trash")
      try await converge([ann, ben, other], on: server)
      for phone in [ann, ben, other] {
        #expect(try phone.upcoming(.second) == ["Bins"])
        #expect(try phone.open(.second).isEmpty && phone.deleted(.second).isEmpty)
      }
    }
  }

  // The entry that checking off the trash made is permanently deleted. Putting the trash back and doing it again
  // makes another, even once Ben, who hadn't heard that Ann did just that, has put it back too, which leaves it
  // to call for the very entry that is gone.
  @Test(arguments: [false, true])
  func puttingBackWhatMadeItMakesAnother(isBackTwice: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addTurns("Trash", "Bins")
      let trash = try ben.task("Trash").id
      ben.time.set(10)
      try ben.complete("Trash")
      #expect(try await server.settle(ben, ann, other) == [])
      if isBackTwice {
        ben.time.set(50)
        try ben.household.setCompleted(trash, false)
        ann.time.set(20)
        try ann.household.setCompleted(trash, false)
        try ann.household.setCompleted(trash, true)
      }
      ann.time.set(30)
      try ann.delete("Bins")
      try ann.erase("Bins")
      #expect(try await server.settle(ann, ben, other) == [])
      if !isBackTwice {
        ben.time.set(50)
        #expect(try ben.upcoming(.second).isEmpty)
        try ben.household.setCompleted(trash, false)
      }
      #expect(try ben.open(.second) == ["Trash"])
      ben.time.set(60)
      try ben.complete("Trash")
      #expect(try await server.settle(ben, ann, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.upcoming(.second) == ["Bins"])
        #expect(try phone.completed(.second) == ["Trash"])
      }
    }
  }

  // Ben permanently deletes the dishes from a kitchen project's template, and ends that. When he schedules the
  // kitchen again, which has dishes still, so do its next entries.
  @Test func aTemplateMadeAnewHasWhatWasErasedFromIt() async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addProject("Kitchen", "Dishes", "Floor")
      try ben.add("Trash", to: .second)
      try ben.schedule("Kitchen", after: "Trash")
      let dishes = try #require(
        try ben.keptTemplate("Kitchen").tasks.first { $0.title == "Dishes" }
      )
      ben.time.set(10)
      try ben.household.delete(dishes.id)
      try ben.household.erase(dishes.id)
      #expect(try await server.settle(ben, ann, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.keptTemplate("Kitchen").tasks.map(\.title) == ["Floor"])
      }
      ben.time.set(20)
      try ben.edit("Trash") { ($0.picked, $0.repeats) = (nil, nil) }
      ben.time.set(30)
      try ben.schedule("Kitchen", after: "Trash")
      #expect(try await server.settle(ben, ann, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.keptTemplate("Kitchen").tasks.map(\.title) == ["Dishes", "Floor"])
      }
      ben.time.set(40)
      try ben.complete("Trash")
      #expect(try await server.settle(ben, ann, other) == [])
      for phone in [ann, ben, other] {
        let entry = try #require(try phone.list(of: .second).upcoming.first)
        #expect(entry.tasks.map(\.title) == ["Dishes", "Floor"])
      }
    }
  }

  // A project's waiting entry that a task was permanently deleted from isn't as it was made, so putting back what
  // made it leaves it.
  @Test func anEntryThatLostATaskStays() async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addProject("Kitchen", "Dishes", "Floor")
      try ben.add("Trash", to: .second)
      try ben.schedule("Kitchen", after: "Trash")
      try ben.delete("Kitchen")
      let trash = try ben.task("Trash").id
      ben.time.set(10)
      try ben.complete("Trash")
      ben.time.set(20)
      let entry = try #require(try ben.list(of: .second).upcoming.first)
      try ben.household.delete(#require(entry.tasks.first { $0.title == "Dishes" }).id)
      try ben.erase("Dishes")
      #expect(try await server.settle(ben, ann, other) == [])
      ann.time.set(30)
      try ann.household.setCompleted(trash, false)
      #expect(try await server.settle(ann, ben, other) == [])
      for phone in [ann, ben, other] {
        let entry = try #require(try phone.list(of: .second).upcoming.first)
        #expect(entry.tasks.map(\.title) == ["Floor"])
        #expect(try phone.open(.second) == ["Trash"])
      }
    }
  }
}

// What the server erases by itself, 37 days after someone deleted it, by a clock that only the test moves.
@Suite(.timeLimit(.minutes(5)))
struct ExpiryTests {
  enum Kind: CaseIterable { case assigned, hidden, withPhoto, project, inAProject, skipped }

  // Not a moment before, and from both phones as each syncs.
  @Test(arguments: Kind.allCases)
  func aDeletedTaskIsGoneAfter37Days(kind: Kind) async throws {
    let photo = kind == .withPhoto ? try await samplePhoto() : nil
    let clock = SharedClock()
    try await withPhones(clock: clock) { server, ann, ben, other in
      switch kind {
      case .assigned: try ann.add("Shelf", to: .second)
      case .hidden: try ben.add("Shelf", to: .second, isPrivate: true)
      case .withPhoto: try ben.add("Shelf", to: .second, photo: photo)
      case .project: try ben.addProject("Shelf", "Measure", "Paint")
      case .inAProject: try ben.addProject("Hall", "Shelf")
      case .skipped: try ben.addTurns("Shelf", "Next")
      }
      #expect(try await server.settle(ann, ben, other) == [])
      ben.time.set(10)
      if kind == .skipped {
        try ben.skip("Shelf")
      } else {
        let hall = kind == .inAProject ? try ben.task("Hall").tasks.first : nil
        try ben.household.delete(hall?.id ?? ben.task("Shelf").id)
      }
      #expect(try await server.settle(ben, ann, other) == [])
      let all = try ben.titles()

      try await clock.pass(37 * day)
      #expect(try await server.settle(ann, ben, other) == [])
      #expect(try ben.titles() == all)
      if let photo { #expect(server.keeps(photo)) }
      try await clock.pass(day)
      #expect(try await server.settle(ann, ben, other) == [])
      let left =
        switch kind {
        case .assigned, .hidden, .withPhoto, .project: [String]()
        case .inAProject: ["Hall"]
        // The next entry, and both templates.
        case .skipped: ["Next", "Next", "Shelf"]
        }
      for phone in [ann, ben, other] {
        #expect(try phone.titles() == left)
        #expect(try phone.photos().isEmpty)
      }
      // The next sweep of photos finds that nothing names it.
      try await clock.pass(day)
      if let photo { #expect(!server.keeps(photo)) }
    }
  }

  // Someone puts it back on the 30th day, without a connection until later. The server waits a week for that, and
  // whatever comes later is dropped.
  @Test(arguments: [(29, true), (36, true), (38, false)])
  func aPutBackHasAWeekToReachTheServer(syncs: Int, isKept: Bool) async throws {
    let clock = SharedClock()
    try await withPhones(clock: clock) { server, ann, ben, other in
      try ann.addProject("Trip", "Book")
      #expect(try await server.settle(ann, ben, other) == [])
      ann.time.set(10)
      try ann.delete("Trip")
      #expect(try await server.settle(ann, ben, other) == [])
      ben.time.set(29 * day)
      try ben.restore("Trip")
      try await clock.pass(syncs * day)
      #expect(await ben.sync() == .synced)
      try await clock.pass(40 * day)
      #expect(try await server.settle(ben, ann, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.open(.second) == (isKept ? ["Trip"] : []))
        #expect(try phone.titles() == (isKept ? ["Book", "Trip"] : []))
      }
    }
  }

  // Ben puts the skipped trash back in time, which takes back the bins that it had scheduled, but his phone syncs only
  // once the server has erased the trash. The bins still come.
  @Test func whatAnExpiredEntryScheduledStays() async throws {
    let clock = SharedClock()
    try await withPhones(clock: clock) { server, ann, ben, other in
      try ben.addTurns("Trash", "Bins")
      ben.time.set(10)
      try ben.skip("Trash")
      #expect(try await server.settle(ben, ann, other) == [])
      ben.time.set(29 * day)
      try ben.restore("Trash")
      try await clock.pass(38 * day)
      for phone in [ann, ben, other] { phone.time.set(38 * day) }
      try await converge([ben, ann, other], on: server)
      for phone in [ann, ben, other] {
        // They started long ago.
        #expect(try phone.open(.second) == ["Bins"] && phone.upcoming(.second).isEmpty)
      }
    }
  }

  // Unlike once someone permanently deletes it.
  @Test func aRepeatingProjectsHistoryKeepsIt() async throws {
    let clock = SharedClock()
    try await withPhones(clock: clock) { server, ann, ben, other in
      try ann.addProject(
        "Chores",
        "Dust",
        repeats: RepeatRule(every: 1, .done(.day), zone: zone)
      )
      try ann.addTask("Mop", in: "Chores", "Bucket")
      try ann.complete("Mop")
      ann.time.set(10)
      try ann.complete("Chores")
      try ann.delete("Mop")
      #expect(try await server.settle(ann, ben, other) == [])
      try await clock.pass(38 * day)
      other.time.set(38 * day)
      try other.complete("Chores")
      #expect(try await server.settle(other, ann, ben) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.titles() == ["Chores", "Dust"])
        #expect(try phone.pastTurns("Chores") == [["Dust"], ["Dust", "Mop *", "Bucket"]])
      }
    }
  }

  // A task that Ben added to his project while Ann deleted it stays on both people's phones once the project goes,
  // though his heard of that only then.
  @Test func aTaskAddedMeanwhileStaysOnBothPhones() async throws {
    let clock = SharedClock()
    try await withPhones(clock: clock) { server, ann, ben, other in
      try ben.addProject("Trip", "Book")
      #expect(try await server.settle(ben, ann, other) == [])
      ben.link.goOffline()
      ann.time.set(10)
      try ann.delete("Trip")
      ben.time.set(20)
      try ben.addTask("Tent", in: "Trip")
      #expect(await ann.sync() == .synced)
      try await clock.pass(38 * day)
      for phone in [ann, ben, other] { phone.time.set(38 * day) }
      ben.link.reconnect()
      for phone in [ben, ann, other, ben] { #expect(await phone.sync() == .synced) }
      #expect(try await server.settle(ann, ben, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.titles() == ["Tent"])
        #expect(try phone.open(.second) == ["Tent"])
      }
    }
  }

  // A backup from while the shelf and the box were deleted is restored, once their 37 days are over or before. Ben had
  // put the shelf back in time, which the server hears of again only from the phones, and gets a week for that. The
  // box goes then.
  @Test(arguments: [30, 40])
  func aRestoredBackupKeepsWhatWasPutBackSince(restored: Int) async throws {
    try await withRestoredBackup(
      from: 0,
      restored: restored,
      { server, ann, ben in
        for title in ["Shelf", "Box"] { try ann.add(title, to: .second) }
        ann.time.set(10)
        for title in ["Shelf", "Box"] { try ann.delete(title) }
        #expect(try await server.settle(ann, ben) == [])
      },
      since: { server, ann, ben in
        ben.time.set(12 * day)
        try ben.restore("Shelf")
        #expect(try await server.settle(ben, ann) == [])
      },
      after: { server, clock, ann, ben in
        #expect(try await server.settle(ben, ann) == [])
        try await clock.pass(7 * day - 1)
        #expect(try await server.settle(ben, ann) == [])
        for phone in [ann, ben] {
          #expect(try phone.open(.second) == ["Shelf"] && phone.titles() == ["Box", "Shelf"])
        }
        try await clock.pass(day)
        #expect(try await server.settle(ben, ann) == [])
        for phone in [ann, ben] {
          #expect(try phone.open(.second) == ["Shelf"] && phone.titles() == ["Shelf"])
        }
      }
    )
  }

  // Nothing used the templates of two turns as the server was backed up, but Ann's phone, which had no connection,
  // brings an entry soon after. Once that backup is restored, over a week later, they stay.
  @Test func aRestoredBackupKeepsTheTemplatesUsedSince() async throws {
    try await withRestoredBackup(
      from: 1,
      restored: 12,
      { server, ann, ben in
        try ben.addTurns("Trash", "Bins")
        #expect(try await server.settle(ben, ann) == [])
        ann.link.goOffline()
        ann.time.set(10)
        try ann.complete("Trash")
        ben.time.set(20)
        try ben.delete("Trash")
        try ben.erase("Trash")
        #expect(await ben.sync() == .synced)
      },
      since: { server, ann, ben in
        ann.link.reconnect()
        let differences = try await server.settle(ann, ben)
        #expect(differences == [])
      },
      after: { server, clock, ann, ben in
        #expect(try await server.settle(ben, ann) == [])
        try await clock.pass(8 * day)
        #expect(try await server.settle(ben, ann) == [])
        for phone in [ann, ben] {
          #expect(try phone.titles() == ["Bins", "Bins", "Trash"])
          let bins = try phone.list(of: .second)
          #expect(bins.templates.map(\.title).sorted() == ["Bins", "Trash"])
        }
      }
    )
  }

  // Backs the server up this many days after `before`, and restores that on a later day. `since` runs in between, a
  // day after the backup, and `after` once the server has started on it.
  private func withRestoredBackup(
    from backup: Int,
    restored: Int,
    _ before: @Sendable (TestServer, _ ann: TestPhone, _ ben: TestPhone) async throws -> Void,
    since: @Sendable (TestServer, _ ann: TestPhone, _ ben: TestPhone) async throws -> Void,
    after:
      @Sendable (TestServer, SharedClock, _ ann: TestPhone, _ ben: TestPhone) async throws
      -> Void
  ) async throws {
    let server = try testServer()
    let (ann, ben) = (try TestPhone(of: .owner), try TestPhone(of: .second))
    defer {
      server.remove()
      for phone in [ann, ben] { phone.remove() }
    }
    func at(_ days: Int) -> SharedClock {
      SharedClock(at: PhoneTime.start.addingTimeInterval(Double(days * day)))
    }
    var clock = at(0)
    try await server.session([ann, ben], clock: clock) { [clock] in
      try await before(server, ann, ben)
      if backup > 0 { try await clock.pass(backup * day) }
    }
    try server.backUp()
    try await server.session([ann, ben], clock: at(backup + 1)) {
      try await since(server, ann, ben)
    }
    clock = at(restored)
    try await server.restore(clock: clock)
    try await server.session([ann, ben], clock: clock) { [clock] in
      await clock.sleeping(for: .seconds(day), by: 2)
      try await after(server, clock, ann, ben)
    }
    for phone in [ann, ben] { #expect(phone.reporter.reported.isEmpty) }
  }

  // The entry that a put back took away has nothing left to put back, but its record waits as long. The next
  // check-off makes another.
  @Test func anEntryThatWasTakenBackGoes() async throws {
    let clock = SharedClock()
    try await withPhones(clock: clock) { server, ann, ben, other in
      let (trash, entry) = try ben.makeKitchen()
      #expect(try await server.settle(ben, ann, other) == [])
      ann.time.set(20)
      try ann.household.setCompleted(trash, false)
      #expect(try await server.settle(ann, ben, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.open(.second) == ["Trash"] && phone.upcoming(.second).isEmpty)
        #expect(try phone.record(.task, entry.id)?.isTakenBack == true)
      }
      try await clock.pass(38 * day)
      #expect(try await server.settle(ann, ben, other) == [])
      for phone in [ann, ben, other] { #expect(try phone.record(.task, entry.id) == nil) }
      ben.time.set(38 * day)
      try ben.complete("Trash")
      #expect(try await server.settle(ben, ann, other) == [])
      for phone in [ann, ben, other] {
        let entry = try #require(try phone.list(of: .second).upcoming.first)
        #expect(entry.tasks.map(\.title) == ["Dishes", "Floor"])
      }
    }
  }

  // A put back leaves an entry that someone deleted a task from, also once nothing is left of the task to tell.
  @Test func anEntryStaysChangedOnceItsTaskIsGone() async throws {
    let clock = SharedClock()
    try await withPhones(clock: clock) { server, ann, ben, other in
      let (trash, entry) = try ben.makeKitchen()
      ben.time.set(20)
      try ben.household.delete(#require(entry.tasks.first).id)
      #expect(try await server.settle(ben, ann, other) == [])
      try await clock.pass(38 * day)
      #expect(try await server.settle(ben, ann, other) == [])
      for phone in [ann, ben, other] { phone.time.set(38 * day) }
      try ann.household.setCompleted(trash, false)
      #expect(try await server.settle(ann, ben, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.open(.second).sorted() == ["Kitchen", "Trash"])
        #expect(try phone.task("Kitchen").id == entry.id)
        #expect(try phone.task("Kitchen").tasks.map(\.title) == ["Floor"])
      }
    }
  }

  // The template of a task goes a week after the last thing that used it, and not while anything does, even an entry
  // that is done or one that scheduled it.
  @Test func aTemplateGoesOnceNothingUsesIt() async throws {
    let clock = SharedClock()
    try await withPhones(clock: clock) { server, ann, ben, other in
      try ben.addProject("Kitchen", "Dishes")
      try ben.add("Trash", to: .second)
      try ben.schedule("Kitchen", after: "Trash")
      ben.time.set(10)
      try ben.delete("Kitchen")
      try ben.erase("Kitchen")
      try ben.complete("Trash")
      let entry = try #require(try ben.list(of: .second).upcoming.first)
      try ben.household.delete(entry.id)
      try ben.erase("Kitchen")
      #expect(try await server.settle(ben, ann, other) == [])
      try await clock.pass(40 * day)
      #expect(try await server.settle(ben, ann, other) == [])
      // The trash that is done still calls for the template if someone puts that back.
      #expect(try ann.titles() == ["Dishes", "Kitchen", "Trash"])

      ben.time.set(40 * day)
      try ben.delete("Trash")
      try ben.erase("Trash")
      #expect(try await server.settle(ben, ann, other) == [])
      try await clock.pass(day)
      try await clock.pass(6 * day)
      #expect(try await server.settle(ben, ann, other) == [])
      #expect(try ann.titles() == ["Dishes", "Kitchen"])
      try await clock.pass(day)
      #expect(try await server.settle(ben, ann, other) == [])
      for phone in [ann, ben, other] { #expect(try phone.records().isEmpty) }
    }
  }
}

// Syncs the phones in this order until they agree, each settling as its app does what the others' edits left.
private func converge(_ phones: [TestPhone], on server: TestServer) async throws {
  for _ in 0..<3 {
    for phone in phones {
      #expect(await phone.sync() == .synced)
      try phone.household.settleChains()
      try phone.household.settleProjects()
      try phone.household.makeOwedEntries()
    }
  }
  #expect(try await server.settle(phones[0], phones[1], phones[2]) == [])
}

private func samplePhoto() async throws -> PreparedPhoto {
  try await PhotoPreparation.photo(from: SamplePicture.ofTask)
}

extension SharedClock {
  // Passes this many seconds, and returns once the server's daily work is done.
  fileprivate func pass(_ seconds: Int) async throws {
    await sleeping(for: .seconds(day), by: 2)
    advance(by: .seconds(seconds))
    await sleeping(for: .seconds(day), by: 2)
  }
}

extension HarnessServer {
  // Whether the server still has a photo, whether or not anything names it.
  fileprivate func keeps(_ photo: PreparedPhoto) -> Bool {
    let file = "photos/\(photo.address.prefix(2))/\(photo.address).jpg"
    return FileManager.default.fileExists(atPath: directory.appending(path: file).path)
  }
}

extension TestPhone {
  // Ben's project with these tasks.
  fileprivate func addProject(
    _ title: String,
    _ tasks: String...,
    repeats: RepeatRule? = nil
  ) throws {
    try add(title, to: .second, due: repeats.map { _ in Due(at: minute(60)) }) {
      ($0.isProject, $0.repeats) = (true, repeats)
    }
    for task in tasks { try addTask(task, in: title) }
  }

  // Adds a task with these items to a project.
  fileprivate func addTask(_ title: String, in project: String, _ items: String...) throws {
    let project = try task(project)
    try add(title, to: project.list) {
      $0.project = project.id
      $0.checklist = items.map { TaskDraft.Item(text: $0) }
    }
  }

  // Two chores of Ben's that take turns, each 3 days after the other, with an entry of the first.
  fileprivate func addTurns(_ first: String, _ second: String) throws {
    for title in [second, first] { try add(title, to: .second) }
    try schedule(second, after: first)
    let template = try #require(try record(.task, task(first).id)).templateID
    let opened = TaskDraft(try keptTemplate(second), for: .second)
    var draft = opened
    draft.repeats = RepeatRule(every: 3, .done(.day), zone: zone)
    draft.picked = template
    try household.save(draft, over: opened, to: keptTemplate(second).id)
    try delete(second)
    try erase(second)
  }

  // Ben's kitchen, a project that comes up after the trash, as it was made by checking that off, with the trash's
  // ID.
  fileprivate func makeKitchen() throws -> (trash: UUID, entry: TaskItem) {
    try addProject("Kitchen", "Dishes", "Floor")
    try add("Trash", to: .second)
    try schedule("Kitchen", after: "Trash")
    try delete("Kitchen")
    let trash = try task("Trash").id
    time.set(10)
    try complete("Trash")
    return (trash, try #require(try list(of: .second).upcoming.first))
  }

  // Has checking off one task schedule another, as the form does.
  fileprivate func schedule(_ picked: String, after title: String) throws {
    let id = try task(picked).id
    let template = try #require(try record(.task, id)).templateID
    try edit(title) {
      $0.repeats = RepeatRule(every: 3, .done(.day), zone: zone)
      $0.picked = template
    }
  }

  fileprivate func keptTemplate(_ title: String) throws -> TaskItem {
    try #require(try list(of: .second).templates.first { $0.title == title })
  }

  private func inTrash(_ title: String) throws -> DeletedTask {
    let deleted = try Person.allCases.flatMap { try list(of: $0).deleted }
    return try #require(deleted.first { $0.title == title }, "No deleted task \(title)")
  }

  // Permanently deletes a deleted task, from either list.
  fileprivate func erase(_ title: String) throws { try household.erase(inTrash(title).id) }

  // What the app says before that.
  fileprivate func erasure(_ title: String) throws -> String {
    try household.erasure(of: inTrash(title)).message
  }

  // The titles of all that the phone holds, deleted or not.
  fileprivate func titles() throws -> [String] { try records().map { $0.string(.title) }.sorted() }

  // What each past turn of a project has, the latest first: each task and then its items, such as "Mop *" for one
  // that was done.
  fileprivate func pastTurns(_ title: String) throws -> [[String]] {
    try task(title).history(in: household.calendar)
      .map { entry in
        entry.items.flatMap { [$0] + $0.items }.map { $0.isChecked ? "\($0.text) *" : $0.text }
      }
  }

  // The status that the server answers this phone's person with, when asked for a photo.
  fileprivate func answer(for photo: PreparedPhoto) async throws -> Int {
    let request = server.request(
      "GET",
      SyncAPI.Path.photo(photo.address),
      member: try store.member()
    )
    return try await link.send(request).1.statusCode
  }
}
