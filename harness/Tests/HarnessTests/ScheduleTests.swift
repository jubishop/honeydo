import AppSync
import AppSyncHarness
import AppSyncPhone
import AppSyncServer
import FakeAPNs
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

private let zone = "America/Los_Angeles"
private let dayLength = 24 * 3600

// What becomes of tasks that schedule each other as phones act on them apart, and an older build among them.
@Suite(.timeLimit(.minutes(5)))
struct ScheduleTests {
  // The kitchen can be checked off on two phones, or skipped on one of them, before either has heard.
  enum Apart: CaseIterable { case bothCheckOff, skipsLast, skipsFirst }

  @Test(arguments: Apart.allCases, [false, true])
  func theSameEntryDoneOnTwoPhonesSchedulesOne(apart: Apart, isBenFirst: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try ann.addCircle(on: .second)
      #expect(try await server.settle(ann, ben, other) == [])
      ben.time.set(10)
      if apart == .skipsFirst { try ben.skip("Kitchen") } else { try ben.complete("Kitchen") }
      other.time.set(20)
      if apart == .skipsLast { try other.skip("Kitchen") } else { try other.complete("Kitchen") }
      let order = isBenFirst ? [ben, other, ann] : [other, ann, ben]
      #expect(try await server.settle(order[0], order[1], order[2]) == [])
      for phone in order {
        #expect(try phone.open(.second) == ["Bathroom"])
        #expect(try phone.upcoming(.second) == ["Bathroom"])
        #expect(try phone.completed(.second) == ["Kitchen"])
        #expect(try phone.deleted(.second).isEmpty)
        #expect(try phone.templates(.second) == ["Kitchen", "Bathroom"])
      }
      let made = try order.map { try $0.list(of: .second).upcoming[0] }
      #expect(Set(made.map(\.id)).count == 1 && Set(made.map(\.start)).count == 1)
      // What the entry was made from says who assigned it.
      #expect(made.allSatisfy { $0.assignedBy == .owner })
    }
  }

  // Ann changes the template while Ben, who hasn't heard, checks off what schedules it. His entry is what his
  // phone knew, and the one after it is as she has it.
  @Test(arguments: [false, true])
  func aCheckOffMeetsAnEditOfTheTemplate(isAnnFirst: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try ann.addCircle(on: .second)
      try ann.delete("Bathroom")
      #expect(try await server.settle(ann, ben, other) == [])
      ann.time.set(isAnnFirst ? 10 : 20)
      let template = try ann.template("Bathroom")
      let opened = TaskDraft(template, for: .owner)
      var draft = opened
      draft.title = "Bathroom and hall"
      draft.checklist = [TaskDraft.Item(text: "Mop")]
      try ann.household.save(draft, over: opened, to: template.id)
      ben.time.set(isAnnFirst ? 20 : 10)
      try ben.complete("Kitchen")
      #expect(try await server.settle(ben, ann, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.upcoming(.second) == ["Bathroom"])
        #expect(try phone.task("Bathroom").checklist.isEmpty)
        // The kitchen comes after either, whose titles differ.
        #expect(try phone.templates(.second) == ["Kitchen", "Bathroom and hall", "Kitchen"])
      }

      // Around once more.
      for (index, title) in ["Bathroom", "Kitchen"].enumerated() {
        for phone in [ann, ben, other] { phone.time.set((index + 1) * 3 * dayLength + 100) }
        #expect(try ben.open(.second) == [title])
        try ben.household.setCompleted(ben.list(of: .second).open[0].id, true)
      }
      #expect(try await server.settle(ben, ann, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.upcoming(.second) == ["Bathroom and hall"])
        #expect(try phone.task("Bathroom and hall").checklist.map(\.text) == ["Mop"])
      }
    }
  }

  // Ben puts the kitchen back while his other phone, which hasn't heard, changes the entry that came of it, or
  // does it. The entry stays, and the kitchen's next check-off makes another.
  @Test(arguments: [false, true])
  func anEntryThatSomeoneChangedOutlastsPuttingBack(isDone: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addCircle(on: .second)
      try ben.delete("Bathroom")
      ben.time.set(10)
      try ben.complete("Kitchen")
      #expect(try await server.settle(ben, ann, other) == [])
      ben.time.set(20)
      let kitchen = try ben.list(of: .second).completed[0].id
      try ben.household.setCompleted(kitchen, false)
      #expect(try ben.upcoming(.second).isEmpty)
      ann.time.set(30)
      if isDone {
        try ann.complete("Bathroom")
      } else {
        try ann.edit("Bathroom") { $0.note = "Use the new mop" }
      }
      #expect(try await server.settle(ben, ann, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.open(.second) == ["Kitchen"])
        #expect(try phone.upcoming(.second) == [isDone ? "Kitchen" : "Bathroom"])
        #expect(try phone.completed(.second) == (isDone ? ["Bathroom"] : []))
      }
      ben.time.set(40)
      try ben.household.setCompleted(kitchen, true)
      #expect(try await server.settle(ben, ann, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.upcoming(.second).count { $0 == "Bathroom" } == (isDone ? 1 : 2))
      }
    }
  }

  // Ben's other phone moves a task out of the kitchen project that came of his trash. He puts the trash back on the
  // first, whether that has heard or not, and the project stays without the task.
  @Test(arguments: [false, true])
  func anEntryThatATaskLeftOutlastsPuttingBack(isHeard: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try checkOffTrash(of: ben)
      try await settle(server, [ben, ann, other])
      other.time.set(20)
      try other.edit("Mop") { $0.project = nil }
      if isHeard { try await settle(server, [other, ben, ann]) }
      ben.time.set(30)
      try ben.household.setCompleted(ben.list(of: .second).completed[0].id, false)
      #expect(try ben.upcoming(.second) == (isHeard ? ["Kitchen"] : []))
      try await settle(server, [ben, other, ann])
      for phone in [ann, ben, other] {
        #expect(try phone.open(.second) == ["Mop", "Trash"])
        let entries = try phone.list(of: .second).upcoming
        #expect(entries.map(\.title) == ["Kitchen"])
        #expect(entries.first?.tasks.map(\.title) == ["Dishes"])
      }
    }
  }

  // Ben hides his trash, whose template Ann's phone then lacks, and Ann takes a task out of the kitchen project that
  // came of it and hides that, at once or later, so Ben's phones lack the task. The project still stays.
  @Test(arguments: [false, true])
  func anEntryThatATaskLeftOutOfSightOutlastsPuttingBack(isHiddenAtOnce: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try checkOffTrash(of: ben)
      ben.time.set(15)
      try ben.edit("Trash") { $0.isPrivate = true }
      try await settle(server, [ben, ann, other])
      #expect(try ann.templates(.second).isEmpty)
      ann.time.set(20)
      try ann.edit("Mop") { ($0.project, $0.list, $0.isPrivate) = (nil, .owner, isHiddenAtOnce) }
      if !isHiddenAtOnce {
        try await settle(server, [ann, ben, other])
        ann.time.set(25)
        try ann.edit("Mop") { $0.isPrivate = true }
      }
      try await settle(server, [ann, ben, other])
      #expect(try ben.open(.owner).isEmpty)
      ben.time.set(30)
      try ben.household.setCompleted(ben.list(of: .second).completed[0].id, false)
      try await settle(server, [ben, ann, other])
      for phone in [ann, ben, other] {
        let entries = try phone.list(of: .second).upcoming
        #expect(entries.map(\.title) == ["Kitchen"])
        #expect(entries.first?.tasks.map(\.title) == ["Dishes"])
      }
    }
  }

  // Checks off a trash that schedules a kitchen project with two tasks, which he then takes off his list.
  private func checkOffTrash(of ben: TestPhone) throws {
    try ben.add("Trash", to: .second)
    try ben.add("Kitchen", to: .second) { $0.isProject = true }
    let kitchen = try ben.task("Kitchen").id
    for title in ["Dishes", "Mop"] { try ben.add(title, to: .second) { $0.project = kitchen } }
    try ben.schedule("Kitchen", after: "Trash")
    try ben.delete("Kitchen")
    ben.time.set(10)
    try ben.complete("Trash")
  }

  // What Ann does, and when each phone syncs, around Ben putting back the kitchen that he did.
  enum Step { case skips, putsBack, erasesKitchen, annSyncs, benPutsKitchenBack, benSyncs }

  // Ann skips the bathroom that came of the kitchen, and may put it back or permanently delete the kitchen, while Ben
  // puts the kitchen back. In every order of that, and whatever either has heard by then, the bathroom is as she left
  // it: skipped, with the next kitchen, or back.
  @Test(
    arguments: ([
      [.skips], [.skips, .putsBack], [.skips, .erasesKitchen], [.erasesKitchen, .skips],
    ] as [[Step]])
    .flatMap(orders)
  )
  func aSkippedEntryStaysAsItWasLeft(order: [Step]) async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addCircle(on: .second)
      try ben.delete("Bathroom")
      ben.time.set(10)
      let kitchen = try ben.task("Kitchen").id
      try ben.complete("Kitchen")
      let bathroom = try ben.task("Bathroom").id
      #expect(try await server.settle(ben, ann, other) == [])
      for (index, step) in order.enumerated() {
        for phone in [ann, ben] { phone.time.set(20 + index) }
        switch step {
        case .skips: try ann.skip("Bathroom")
        case .putsBack: try ann.household.restore(bathroom)
        case .erasesKitchen:
          try ann.household.delete(kitchen)
          try ann.household.erase(kitchen)
        case .annSyncs: #expect(await ann.sync() == .synced)
        case .benPutsKitchenBack: try ben.household.setCompleted(kitchen, false)
        case .benSyncs: #expect(await ben.sync() == .synced)
        }
      }
      try await converge([ben, ann, other], on: server)
      let isSkipped = !order.contains(.putsBack)
      for phone in [ann, ben, other] {
        let list = try phone.list(of: .second)
        #expect(list.open.map(\.title) == (order.contains(.erasesKitchen) ? [] : ["Kitchen"]))
        #expect(list.upcoming.map(\.title) == [isSkipped ? "Kitchen" : "Bathroom"])
        let gone = list.deleted.first { $0.id == bathroom }
        #expect(gone?.isSkipped == (isSkipped ? true : nil))
        #expect(gone?.deletedBy == (isSkipped ? .owner : nil))
      }
    }
  }

  // Every order of Ann's steps with a sync of hers anywhere among them, and Ben's putting the kitchen back with one
  // of his, but for those in which either hears first that what they would skip or put back is gone.
  private static func orders(of steps: [Step]) -> [[Step]] {
    func inserting(_ step: Step, in steps: [Step]) -> [[Step]] {
      (0...steps.count).map { steps[..<$0] + [step] + steps[$0...] }
    }
    func merging(_ some: ArraySlice<Step>, _ others: ArraySlice<Step>) -> [[Step]] {
      guard let first = some.first, let other = others.first else { return [Array(some + others)] }
      return merging(some.dropFirst(), others).map { [first] + $0 }
        + merging(some, others.dropFirst()).map { [other] + $0 }
    }
    let impossible: [[Step]] = [
      [.benPutsKitchenBack, .benSyncs, .annSyncs, .skips],
      [.erasesKitchen, .annSyncs, .benSyncs, .benPutsKitchenBack],
    ]
    return inserting(.annSyncs, in: steps)
      .flatMap { ann in
        inserting(.benSyncs, in: [.benPutsKitchenBack]).flatMap { merging(ann[...], $0[...]) }
      }
      .filter { order in !impossible.contains { steps in order.filter(steps.contains) == steps } }
  }

  // As above, but the trash, which is permanently deleted, had made a kitchen project. Ben's phone has brought that
  // back by the time it hears that Ann had skipped it. Its tasks went with it, and come back with it.
  @Test func aSkippedProjectKeepsItsTasks() async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addKitchenCircle("Dishes", "Mop")
      ben.time.set(10)
      let trash = try ben.task("Trash").id
      try ben.complete("Trash")
      let kitchen = try ben.task("Kitchen").id
      #expect(try await server.settle(ben, ann, other) == [])
      try ann.household.delete(trash)
      try ann.household.erase(trash)
      #expect(await ann.sync() == .synced)
      ann.time.set(20)
      try ann.skip("Kitchen")
      ben.time.set(30)
      try ben.household.setCompleted(trash, false)
      #expect(await ben.sync() == .synced)
      #expect(try ben.upcoming(.second) == ["Kitchen"])
      try await converge([ann, ben, other], on: server)
      for phone in [ann, ben, other] {
        #expect(try phone.open(.second).isEmpty)
        #expect(try phone.upcoming(.second) == ["Trash"])
        let gone = try phone.list(of: .second).deleted.first { $0.id == kitchen }
        #expect(gone?.isSkipped == true && gone?.tasksAlong == 2)
      }
      ben.time.set(40)
      try ben.household.restore(kitchen)
      // The server reminds of no time from before this.
      let back = try ben.records().first { $0.id == kitchen }?.fields[.deleted]
      #expect(back?.value == .bool(false))
      #expect(back?.clock.time == milliseconds(PhoneTime.start) + 40_000)
      try await converge([ben, ann, other], on: server)
      for phone in [ann, ben, other] {
        let entries = try phone.list(of: .second).upcoming
        #expect(entries.map(\.id) == [kitchen])
        #expect(entries.first?.tasks.map(\.title) == ["Dishes", "Mop"])
      }
    }
  }

  // Both people put the bathroom back, Ben twice, and Ann then skips it, so Ben's phone makes the kitchen after it by a
  // higher count than either had. That isn't putting it back, so it stays skipped, though Ben's other phone, which has
  // heard of none of this, puts back the kitchen that it came of.
  @Test func makingWhatASkipLacksLeavesItSkipped() async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addCircle(on: .second)
      try ben.delete("Bathroom")
      ben.time.set(10)
      let kitchen = try ben.task("Kitchen").id
      try ben.complete("Kitchen")
      let bathroom = try ben.task("Bathroom").id
      #expect(try await server.settle(ben, ann, other) == [])
      ben.time.set(11)
      try ben.complete("Bathroom")
      #expect(try await server.settle(ben, ann) == [])
      for (index, isCompleted) in [false, true, false].enumerated() {
        ben.time.set(12 + index)
        try ben.household.setCompleted(bathroom, isCompleted)
      }
      ann.time.set(20)
      try ann.household.setCompleted(bathroom, false)
      ann.time.set(21)
      try ann.skip("Bathroom")
      ben.time.set(30)
      #expect(try await server.settle(ann, ben) == [])
      try ben.household.makeOwedEntries()
      other.time.set(40)
      try other.household.setCompleted(kitchen, false)
      try await converge([other, ben, ann], on: server)
      for phone in [ann, ben, other] {
        #expect(try phone.open(.second) == ["Kitchen"])
        #expect(try phone.upcoming(.second) == ["Kitchen"])
        let gone = try phone.list(of: .second).deleted.first { $0.id == bathroom }
        #expect(gone?.isSkipped == true && gone?.deletedBy == .owner)
      }
    }
  }

  // Ben puts the kitchen back while his other phone, which hasn't heard, skips it or checks it off later. That
  // counts, though the entry that both had made went when he put it back, so another one comes.
  @Test(arguments: [false, true], [false, true])
  func whatFollowsPuttingBackSchedulesTheNext(isSkippedFirst: Bool, isSkipped: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try ann.addCircle(on: .second)
      try ann.delete("Bathroom")
      #expect(try await server.settle(ann, ben, other) == [])
      ben.time.set(10)
      let kitchen = try ben.task("Kitchen").id
      if isSkippedFirst { try ben.skip("Kitchen") } else { try ben.complete("Kitchen") }
      ben.time.set(20)
      if isSkippedFirst {
        try ben.household.restore(kitchen)
      } else {
        try ben.household.setCompleted(kitchen, false)
      }
      other.time.set(30)
      if isSkipped { try other.skip("Kitchen") } else { try other.complete("Kitchen") }
      try await settle(server, [ben, other, ann])
      for phone in [ann, ben, other] {
        #expect(try phone.open(.second).isEmpty)
        #expect(try phone.upcoming(.second) == ["Bathroom"])
        #expect(try phone.completed(.second) == (isSkipped ? [] : ["Kitchen"]))
        #expect(try phone.templates(.second) == ["Kitchen", "Bathroom"])
      }
    }
  }

  // Both of Ben's phones put the kitchen back, one of them twice. The later count is the lower one, whose entry
  // went with the second time, and the next check-off still makes one, on either phone.
  @Test(arguments: [false, true])
  func puttingBackOnTwoPhonesSchedulesTheNext(isDoneApart: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addCircle(on: .second)
      try ben.delete("Bathroom")
      ben.time.set(10)
      let kitchen = try ben.task("Kitchen").id
      try ben.complete("Kitchen")
      #expect(try await server.settle(ben, ann, other) == [])
      for (index, isCompleted) in [false, true, false].enumerated() {
        ben.time.set(20 + index)
        try ben.household.setCompleted(kitchen, isCompleted)
      }
      other.time.set(30)
      try other.household.setCompleted(kitchen, false)
      if !isDoneApart { try await settle(server, [ben, other, ann]) }
      other.time.set(40)
      try other.household.setCompleted(kitchen, true)
      try await settle(server, [ben, other, ann])
      for phone in [ann, ben, other] {
        #expect(try phone.open(.second).isEmpty)
        #expect(try phone.upcoming(.second) == ["Bathroom"])
        #expect(try phone.completed(.second) == ["Kitchen"])
      }
    }
  }

  // What becomes of an entry before the check-off that would have made it.
  enum Meanwhile: CaseIterable { case nothing, done, skipped, deleted, inAProject }

  // Both people put the kitchen back, and Ben had checked it off again by then. So it is to do, though the
  // bathroom that came of that is there. Whatever becomes of that one, the next check-off leaves one to do.
  @Test(arguments: Meanwhile.allCases)
  func puttingBackByBothPeopleSchedulesTheNext(meanwhile: Meanwhile) async throws {
    try await withPhones { server, ann, ben, other in
      try await putKitchenBackTwice(server, ann, ben, other)
      for phone in [ann, ben, other] {
        #expect(try phone.open(.second) == ["Kitchen"])
        #expect(try phone.upcoming(.second) == ["Bathroom"])
      }
      let first = try ann.task("Bathroom").id
      ann.time.set(40)
      try ann.end("Bathroom", meanwhile)
      try await settle(server, [ben, other, ann])
      for phone in [ann, ben, other] {
        #expect(try phone.open(.second).contains("Kitchen"))
        #expect(try phone.templates(.second).contains("Bathroom"))
      }
      ben.time.set(50)
      try ben.complete("Kitchen")
      try await settle(server, [ben, other, ann])
      for phone in [ann, ben, other] {
        #expect(try !phone.open(.second).contains("Kitchen"))
        let entries = try phone.list(of: .second).upcoming.filter { $0.title == "Bathroom" }
        #expect(entries.count == 1 && (entries.first?.id == first) == (meanwhile == .nothing))
      }
    }
  }

  // Ben's other phone checks the kitchen off, or skips it, before it hears that he did, and that the bathroom
  // that came of that was done, skipped, or deleted. No other one comes, also when both people had put the kitchen
  // back, and the bathroom from before was deleted, of which the other phone can have heard.
  enum Before: CaseIterable { case nothing, putBackByBoth, putBackByBothUnheard }

  @Test(arguments: Before.allCases, [Meanwhile.done, .skipped, .deleted])
  func anEntryThatEndedStaysTheOnlyOne(before: Before, meanwhile: Meanwhile) async throws {
    try await withPhones { server, ann, ben, other in
      if before == .nothing {
        try ben.addCircle(on: .second)
        try ben.delete("Bathroom")
        #expect(try await server.settle(ben, ann, other) == [])
      } else {
        try await putKitchenBackTwice(server, ann, ben, other)
        ann.time.set(40)
        try ann.delete("Bathroom")
        #expect(try await server.settle(ann, ben) == [])
        if before == .putBackByBoth { #expect(await other.sync() == .synced) }
      }
      ben.time.set(50)
      try ben.complete("Kitchen")
      #expect(try await server.settle(ben, ann) == [])
      ann.time.set(60)
      try ann.end("Bathroom", meanwhile)
      #expect(try await server.settle(ann, ben) == [])
      other.time.set(70)
      if meanwhile == .skipped { try other.skip("Kitchen") } else { try other.complete("Kitchen") }
      try await settle(server, [other, ben, ann])
      for phone in [ann, ben, other] {
        #expect(try !phone.open(.second).contains("Kitchen"))
        #expect(try !phone.upcoming(.second).contains("Bathroom"))
        #expect(try phone.completed(.second).contains("Bathroom") == (meanwhile == .done))
      }
    }
  }

  // Each of the two puts the kitchen back before hearing that the other did. Ben has checked it off again since,
  // which made another bathroom.
  private func putKitchenBackTwice(
    _ server: TestServer,
    _ ann: TestPhone,
    _ ben: TestPhone,
    _ other: TestPhone
  ) async throws {
    try ben.addCircle(on: .second)
    try ben.delete("Bathroom")
    ben.time.set(10)
    let kitchen = try ben.task("Kitchen").id
    try ben.complete("Kitchen")
    #expect(try await server.settle(ben, ann, other) == [])
    ben.time.set(20)
    try ben.household.setCompleted(kitchen, false)
    ben.time.set(21)
    try ben.household.setCompleted(kitchen, true)
    ann.time.set(30)
    try ann.household.setCompleted(kitchen, false)
    try await settle(server, [ben, other, ann])
  }

  // Ben's phone has the build before templates, which takes the kitchen for an ordinary task. His other phone
  // makes the entry as of then, and Ann hears of the check-off once.
  @MainActor
  @Test func anOlderBuildsCheckOffSchedulesTheNext() async throws {
    try await withNotifiedPhones { @MainActor run throws in
      let (ann, ben) = (run.ann, run.ben)
      let updated = try TestPhone(of: .second, now: { run.clock.instant })
      defer { updated.remove() }
      updated.link.connect(ann.link.client)
      ben.link.hide([
        .task: [.repeats, .template, .timesPutBack, .scheduled, .skipped, .takenBack],
        .template: Set(RecordType.template.fieldNames),
      ])
      ann.time.set(-20)
      try ann.addCircle(on: .second)
      for phone in [ann, ben, updated] { #expect(await phone.sync() == .synced) }
      _ = try await run.heard()
      ben.time.set(10)
      #expect(try ben.templates(.second).isEmpty && !ben.task("Kitchen").hasNext)
      try ben.complete("Kitchen")
      #expect(await ben.sync() == .synced)
      #expect(try await run.heard() == ["Ann: Ben finished a task"])

      updated.time.set(2 * dayLength)
      run.clock.advance(by: .seconds(2 * dayLength))
      let app = updated.app(sleeper: run.clock)
      defer {
        app.setActive(false)
        app.sync.stop()
      }
      #expect(await updated.sync() == .synced)
      await schedules("Bathroom", on: updated)
      for phone in [updated, ann, ben] { #expect(await phone.sync() == .synced) }
      #expect(try await run.heard() == [])
      let checkedOff = Day(
        minute(0),
        in: Pick(template: UUID(), every: 3, .day, zone: zone).calendar
      )
      for phone in [ann, updated] {
        let entry = try #require(try phone.list(of: .second).upcoming.first)
        // Three days after the check-off, rather than after the other phone heard of it.
        #expect(entry.title == "Bathroom")
        #expect(entry.start == .day(checkedOff.adding(days: 3)))
        #expect(try phone.completed(.second) == ["Kitchen"])
      }
    }
  }

  // Ben presses Done on the notification before his phone has the task or its template.
  @MainActor
  @Test func doneOnAPhoneWithoutTheTaskSchedulesTheNext() async throws {
    try await withNotifiedPhones { @MainActor run throws in
      let (ann, ben) = (run.ann, run.ben)
      let app = ben.app(sleeper: run.clock)
      defer {
        app.setActive(false)
        app.sync.stop()
      }
      ann.time.set(-20)
      try ann.addCircle(on: .second)
      #expect(await ann.sync() == .synced)
      _ = try await run.heard()
      let kitchen = try ann.task("Kitchen").id
      ben.time.set(100)
      try ben.household.perform(.done, on: kitchen)
      #expect(await ben.sync() == .synced)
      await schedules("Bathroom", on: ben)
      #expect(try await run.server.settle(ben, ann) == [])
      #expect(try await run.heard() == ["Ann: Ben finished a task"])
      for phone in [ann, ben] {
        #expect(try phone.upcoming(.second) == ["Bathroom"])
        #expect(try phone.completed(.second) == ["Kitchen"])
      }
      // Pressed again, it is done already.
      try ben.household.perform(.done, on: kitchen)
      #expect(try ben.upcoming(.second) == ["Bathroom"])
    }
  }

  // Whatever Ben does with private tasks that schedule each other, Ann's phone hears of nothing, not even that
  // something changed.
  @Test func aPrivateCircleNeverReachesTheOtherPhone() async throws {
    try await withPhones { server, ann, ben, other in
      try ben.add("Rake", to: .second)
      #expect(try await server.settle(ben, ann, other) == [])
      let tag = try await server.feedTag(of: ann)
      let actions: [@Sendable () throws -> Void] = [
        { try ben.addCircle(on: .second, isPrivate: true) },
        { try ben.delete("Bathroom") },
        { try ben.complete("Kitchen") },
        {
          let done = try ben.list(of: .second).completed[0].id
          try ben.household.setCompleted(done, false)
        },
        { try ben.complete("Kitchen") },
        {
          let template = try ben.template("Bathroom")
          let opened = TaskDraft(template, for: .second)
          var draft = opened
          draft.note = "The blue towels"
          try ben.household.save(draft, over: opened, to: template.id)
        },
        { try ben.skip("Bathroom") },
        { try ben.delete("Kitchen") },
        { try ben.restore("Kitchen") },
      ]
      for (index, action) in actions.enumerated() {
        ben.time.set(index + 1)
        try action()
        #expect(try await server.settle(ben, ann, other) == [])
        #expect(try ann.records().map { $0.string(.title) } == ["Rake"])
        #expect(try ann.store.read { try RecordColumns.fetchAll(.template, in: $0) }.isEmpty)
        #expect(try await server.feedTag(of: ann) == tag)
      }
      #expect(try await server.feed(of: ann).removed.isEmpty)
      #expect(try other.templates(.second) == ben.templates(.second))
    }
  }

  // Hiding one hides them all, from when Ann's phone hears, and showing one shows them all again.
  @Test func aCircleTurnsPrivateAndThenVisible() async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addCircle(on: .second)
      try ben.delete("Bathroom")
      ben.time.set(5)
      try ben.complete("Kitchen")
      #expect(try await server.settle(ben, ann, other) == [])
      #expect(try ann.templates(.second) == ["Kitchen", "Bathroom"])

      ben.time.set(10)
      try ben.edit("Bathroom") { $0.isPrivate = true }
      #expect(try await server.settle(ben, ann, other) == [])
      #expect(try ann.templates(.second).isEmpty)
      #expect(try ann.upcoming(.second).isEmpty && ann.completed(.second).isEmpty)
      // Nothing that is left names what is hidden.
      let hidden = try Set(other.list(of: .second).templates.map(\.id))
      #expect(hidden.count == 2)
      for record in try ann.records() {
        #expect(record.id(.template).map(hidden.contains) != true && record.pick == nil)
      }
      let tag = try await server.feedTag(of: ann)
      other.time.set(4 * dayLength)
      ben.time.set(4 * dayLength)
      ann.time.set(4 * dayLength)
      try other.complete("Bathroom")
      #expect(try await server.settle(other, ben, ann) == [])
      #expect(try await server.feedTag(of: ann) == tag)

      try ben.edit("Kitchen") { $0.isPrivate = false }
      #expect(try await server.settle(ben, ann, other) == [])
      for phone in [ann, ben, other] {
        #expect(try phone.upcoming(.second) == ["Kitchen"])
        #expect(try phone.completed(.second).first == "Bathroom")
        #expect(try phone.templates(.second) == ["Bathroom", "Kitchen"])
      }
    }
  }

  // Ben hides the circle while Ann, who hasn't heard, checks one off. Her phone made the entry, which his hides
  // too, and hers hears no more of any.
  @MainActor
  @Test(arguments: [false, true])
  func anEntryMadeWhileTheRestIsHiddenIsHiddenToo(isAnnFirst: Bool) async throws {
    try await withPhones { @MainActor server, ann, ben, other throws in
      try ben.addCircle(on: .second)
      #expect(try await server.settle(ben, ann, other) == [])
      ann.time.set(10)
      try ann.complete("Kitchen")
      ben.time.set(20)
      try ben.edit("Kitchen") { $0.isPrivate = true }
      // It settles what differs by itself.
      let app = ben.app()
      defer {
        app.setActive(false)
        app.sync.stop()
      }
      let model = ListModel(
        household: ben.household,
        viewer: Viewer(person: .second, names: names)
      )
      model.start()
      let order = isAnnFirst ? [ann, ben, other] : [ben, ann, other]
      for _ in 1...2 {
        // What Ben's phones settle by themselves is still to go out after this.
        _ = try await server.settle(order[0], order[1], order[2])
        await until { model.list?.upcoming.first?.isPrivate == true }
        try other.household.settleChains()
      }
      #expect(try await server.settle(ben, other, ann) == [])
      // The bathroom that was there from the start picks nothing, and so was never part of it.
      #expect(try ann.records().map { $0.string(.title) } == ["Bathroom"])
      #expect(try ann.store.read { try RecordColumns.fetchAll(.template, in: $0) }.isEmpty)
      for phone in [ben, other] {
        #expect(try phone.upcoming(.second) == ["Bathroom"])
        #expect(try phone.list(of: .second).upcoming.allSatisfy(\.isPrivate))
        #expect(try phone.completed(.second) == ["Kitchen"])
      }
    }
  }

  // How an entry can be gone from its list. It is taken back when someone puts back what scheduled it.
  enum Gone { case skipped, deleted, takenBack }

  // An entry of Ben's kitchen project goes with the dishes that Ann put in it, or in its template. Then he hides
  // the chain that it was made by, which neither keeps that from being hidden nor comes back.
  @Test(
    arguments: [
      (.skipped, false), (.skipped, true), (.deleted, false), (.deleted, true), (.takenBack, true),
    ] as [(Gone, Bool)]
  )
  func hidingAChainLeavesATaskGoneWithItsProject(gone: Gone, isInTemplate: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addKitchenCircle()
      try await settle(server, [ben, ann, other])
      ann.time.set(5)
      if isInTemplate {
        let template = try ann.template("Kitchen").id
        try ann.add("Dishes", to: .second) { $0.project = template }
        try await settle(server, [ann, ben, other])
      }
      ben.time.set(10)
      try ben.complete("Trash")
      try await settle(server, [ben, ann, other])
      ann.time.set(15)
      let entry = try ann.task("Kitchen").id
      if isInTemplate {
        // What still has them can't be hidden.
        try ann.household.delete(#require(try ann.template("Kitchen").tasks.first).id)
      } else {
        try ann.add("Dishes", to: .second) { $0.project = entry }
      }
      try await settle(server, [ann, ben, other])

      ben.time.set(20)
      switch gone {
      case .skipped: try ben.skip("Kitchen")
      case .deleted: try ben.delete("Kitchen")
      case .takenBack:
        try ben.household.setCompleted(ben.list(of: .second).completed[0].id, false)
      }
      try await settle(server, [ben, ann, other])
      ben.time.set(30)
      try ben.edit("Trash") { $0.isPrivate = true }
      try await settle(server, [ben, ann, other])
      try expectHidden(from: ann, but: entry, canBePutBack: gone != .takenBack, [ben, other])
      guard gone != .takenBack else { return }

      ann.time.set(40)
      try ann.household.restore(entry)
      try await settle(server, [ann, ben, other])
      for phone in [ann, ben, other] {
        let back = try phone.list(of: .second).upcoming.first { $0.id == entry }
        #expect(try #require(back).tasks.map(\.title) == ["Dishes"])
      }
    }
  }

  // Ann, who hasn't heard that Ben hides the chain, checks off his trash, puts the dishes in the kitchen project
  // that comes of it, and skips that.
  @Test(arguments: [false, true])
  func settlingAChainLeavesATaskGoneWithItsProject(isAnnFirst: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addKitchenCircle()
      try await settle(server, [ben, ann, other])
      ann.time.set(10)
      try ann.complete("Trash")
      let entry = try ann.task("Kitchen").id
      try ann.add("Dishes", to: .second) { $0.project = entry }
      try ann.skip("Kitchen")
      ben.time.set(20)
      try ben.edit("Trash") { $0.isPrivate = true }
      try await settle(server, isAnnFirst ? [ann, ben, other] : [ben, other, ann])
      try expectHidden(from: ann, but: entry, canBePutBack: true, [ben, other])
    }
  }

  // Ben skips an entry of his kitchen project that has Ann's dishes in it, which makes one of his trash, and hides
  // the chain. Ann puts the kitchen back, which schedules nothing any more. Whether or not she had heard, the trash
  // stays.
  @Test(arguments: [(false, false), (false, true), (true, false)] as [(Bool, Bool)])
  func puttingBackLeavesWhatWasHidden(hasHeard: Bool, isAnnFirst: Bool) async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addKitchenCircle()
      ben.time.set(10)
      try ben.complete("Trash")
      try await settle(server, [ben, ann, other])
      let entry = try ann.task("Kitchen").id
      ann.time.set(15)
      try ann.add("Dishes", to: .second) { $0.project = entry }
      try await settle(server, [ann, ben, other])
      ben.time.set(20)
      try ben.skip("Kitchen")
      try await settle(server, [ben, ann, other])
      let trash = try #require(try ben.list(of: .second).upcoming.first).id

      ben.time.set(30)
      try ben.edit("Trash") { $0.isPrivate = true }
      if hasHeard { try await settle(server, [ben, ann, other]) }
      ann.time.set(40)
      try ann.household.restore(entry)
      try await settle(server, isAnnFirst ? [ann, ben, other] : [ben, ann, other])
      #expect(try ann.list(of: .second).upcoming.map(\.id) == [entry])
      for phone in [ben, other] {
        let upcoming = try phone.list(of: .second).upcoming
        #expect(Set(upcoming.map(\.id)) == [entry, trash])
        #expect(upcoming.allSatisfy { $0.isPrivate == ($0.id == trash) })
        #expect(upcoming.allSatisfy { $0.hasNext == ($0.id == trash) })
      }
    }
  }

  // Ben adds a task to an entry of his kitchen project while Ann skips that, so it is on his list. It names a
  // project that he then hides, so it is hidden too, and stays so when he shows the rest again.
  @Test func aTaskAddedToAGoneProjectIsHiddenWithIt() async throws {
    try await withPhones { server, ann, ben, other in
      try ben.addKitchenCircle()
      try await settle(server, [ben, ann, other])
      ben.time.set(10)
      try ben.complete("Trash")
      try await settle(server, [ben, ann, other])
      ben.time.set(20)
      let entry = try ben.task("Kitchen").id
      try ben.add("Mop", to: .second) { $0.project = entry }
      ann.time.set(20)
      try ann.skip("Kitchen")
      try await settle(server, [ann, ben, other])
      for phone in [ann, ben, other] { #expect(try phone.open(.second) == ["Mop"]) }

      for (index, isPrivate) in [true, false].enumerated() {
        ben.time.set(30 + index)
        try ben.edit("Trash") { $0.isPrivate = isPrivate }
        try await settle(server, [ben, ann, other])
        #expect(try ann.open(.second).isEmpty)
        #expect(try ann.upcoming(.second) == (isPrivate ? [] : ["Trash"]))
        for phone in [ben, other] {
          let open = try phone.list(of: .second).open
          #expect(open.map(\.title) == ["Mop"] && open.allSatisfy(\.isPrivate))
        }
      }
    }
  }

  // Nothing of the kitchen's chain shows to Ann but one entry, and that only if it can be put back. Nothing that
  // her phone has names what Ben's still show.
  private func expectHidden(
    from ann: TestPhone,
    but entry: UUID,
    canBePutBack: Bool,
    _ bens: [TestPhone],
    sourceLocation: SourceLocation = #_sourceLocation
  ) throws {
    for phone in [ann] + bens {
      let list = try phone.list(of: .second)
      #expect(
        (list.open + list.upcoming).allSatisfy { $0.title == "Trash" && $0.isPrivate },
        sourceLocation: sourceLocation
      )
      #expect(
        list.deleted.contains { $0.id == entry } == canBePutBack,
        sourceLocation: sourceLocation
      )
    }
    for phone in bens {
      #expect(
        try phone.records().filter { $0.string(.title) == "Trash" }.allSatisfy(\.isPrivate),
        sourceLocation: sourceLocation
      )
    }
    let names = try ann.records().filter { $0.pick != nil || $0.id(.template) != nil }
    #expect(names.isEmpty, sourceLocation: sourceLocation)
    let templates = try ann.store.read { try RecordColumns.fetchAll(.template, in: $0) }
    #expect(templates.allSatisfy { $0.projectID != nil }, sourceLocation: sourceLocation)
  }

  // Ben's trash schedules his kitchen project, in which Ann put the dishes, and into whose template she puts the
  // mopping. She hears of either in the next entry as she did of the first dishes.
  @Test func aTaskInAProjectsNextEntryTellsItsAssigner() async throws {
    try await withNotifiedPhones { run in
      let (ann, ben) = (run.ann, run.ben)
      try await NotificationTests.assignInAProject(by: ann, to: ben, on: run.server) {
        $0.notifyWhenDone = true
      }
      #expect(try await run.server.settle(ann, ben) == [])
      ben.time.set(20)
      try ben.add("Trash", to: .second)
      try ben.schedule("Kitchen", after: "Trash")
      #expect(try await run.server.settle(ben, ann) == [])
      let template = try ann.template("Kitchen").id
      ann.time.set(25)
      try ann.add("Mop", to: .second) { draft in
        draft.project = template
        draft.notifyWhenDone = true
      }
      #expect(try await run.server.settle(ann, ben) == [])
      for phone in [ann, ben] {
        #expect(try phone.template("Kitchen").tasks.map(\.assignedBy) == [.owner, .owner])
      }
      ben.time.set(30)
      try ben.complete("Dishes")
      #expect(try await run.server.settle(ben, ann) == [])
      #expect(try await run.heard() == [NotificationTests.done])

      ben.time.set(40)
      try ben.complete("Kitchen")
      try ben.complete("Trash")
      #expect(try await run.server.settle(ben, ann) == [])
      #expect(try await run.heard() == [])
      run.clock.advance(by: .seconds(4 * dayLength))
      ben.time.set(4 * dayLength + 40)
      let entry = try #require(
        try ben.list(of: .second).open.first { $0.title == "Kitchen" }
      )
      #expect(entry.tasks.map(\.title) == ["Dishes", "Mop"])
      for task in entry.tasks {
        #expect(task.assignedBy == .owner)
        try ben.household.setCompleted(task.id, true)
        #expect(try await run.server.settle(ben, ann) == [])
        #expect(try await run.heard() == [NotificationTests.done], "\(task.title)")
      }
    }
  }

  // Ben's own dishes in a project that Ann assigned him.
  @Test func anOwnTaskInAProjectsNextEntryStaysOnesOwn() async throws {
    try await withPhones { server, ann, ben, other in
      try ann.add("Kitchen", to: .second) { $0.isProject = true }
      #expect(try await server.settle(ann, ben, other) == [])
      ben.time.set(10)
      let kitchen = try ben.task("Kitchen").id
      try ben.add("Dishes", to: .second) { $0.project = kitchen }
      try ben.add("Trash", to: .second)
      try ben.schedule("Kitchen", after: "Trash")
      let template = try ben.template("Kitchen")
      ben.time.set(20)
      try ben.complete("Trash")
      #expect(try await server.settle(ben, ann, other) == [])
      let entries = try [ann, ben, other].flatMap { try $0.list(of: .second).upcoming }
      #expect(entries.count == 3)
      for project in [template] + entries {
        #expect(project.title == "Kitchen" && project.assignedBy == .owner)
        #expect(project.tasks.map(\.title) == ["Dishes"])
        #expect(project.tasks.map(\.assignedBy) == [nil])
      }
    }
  }

  // Syncs these phones until each has what they settle by themselves, as the app does whenever one hears of
  // something.
  private func settle(
    _ server: TestServer,
    _ phones: [TestPhone],
    sourceLocation: SourceLocation = #_sourceLocation
  ) async throws {
    for _ in 1...3 {
      #expect(
        try await server.settle(phones[0], phones[1], phones[2]) == [],
        sourceLocation: sourceLocation
      )
      for phone in phones {
        try phone.household.settleProjects()
        try phone.household.settleChains()
        try phone.household.makeOwedEntries()
      }
    }
  }

  // Waits until the app on this phone of Ben's has made an entry.
  @MainActor
  private func schedules(_ title: String, on phone: TestPhone) async {
    let model = ListModel(
      household: phone.household,
      viewer: Viewer(person: .second, names: names)
    )
    model.start()
    await until { model.list?.upcoming.contains { $0.title == title } == true }
  }
}

extension TestPhone {
  // The titles of the templates on a person's list, in the order they come around.
  fileprivate func templates(_ person: Person) throws -> [String] {
    try list(of: person).upcomingRows
      .compactMap { row in
        guard case .template(let row) = row else { return nil }
        return row.template.title
      }
  }

  fileprivate func template(_ title: String) throws -> TaskItem {
    try #require(
      try Person.allCases.flatMap { try list(of: $0).templates }.first { $0.title == title },
      "No template \(title)"
    )
  }

  // Does this to an entry on Ben's list.
  fileprivate func end(_ title: String, _ meanwhile: ScheduleTests.Meanwhile) throws {
    switch meanwhile {
    case .nothing: break
    case .done: try complete(title)
    case .skipped: try skip(title)
    case .deleted: try delete(title)
    case .inAProject:
      try add("Chores", to: .second) { $0.isProject = true }
      let project = try task("Chores").id
      try edit(title) { $0.project = project }
    }
  }

  // Two chores that take turns, each 3 days after the other.
  fileprivate func addCircle(on list: Person, isPrivate: Bool = false) throws {
    for title in ["Bathroom", "Kitchen"] {
      try add(title, to: list, isPrivate: isPrivate) { $0.notifyWhenDone = true }
    }
    try schedule("Bathroom", after: "Kitchen")
    try pick(templateID("Kitchen"), for: template("Bathroom"))
  }

  // Ben's trash, which schedules a kitchen project of his, whose entries schedule the trash again. None of those
  // is there yet.
  fileprivate func addKitchenCircle(_ tasks: String...) throws {
    try add("Kitchen", to: .second) { $0.isProject = true }
    let kitchen = try task("Kitchen").id
    for title in tasks { try add(title, to: .second) { $0.project = kitchen } }
    try add("Trash", to: .second)
    try schedule("Kitchen", after: "Trash")
    try pick(templateID("Trash"), for: template("Kitchen"))
    try delete("Kitchen")
  }

  // Has checking off one task on a list schedule another.
  fileprivate func schedule(_ picked: String, after title: String) throws {
    try pick(templateID(picked), for: task(title))
  }

  private func templateID(_ title: String) throws -> UUID {
    let id = try task(title).id
    return try #require(try records().first { $0.id == id }).templateID
  }

  // Has checking a task off schedule another, by the ID of its template, as the form does.
  private func pick(_ template: UUID, for task: TaskItem) throws {
    let opened = TaskDraft(task, for: try #require(try store.read(Household.person)))
    var draft = opened
    draft.repeats = RepeatRule(every: 3, .done(.day), zone: zone)
    draft.picked = template
    try household.save(draft, over: opened, to: task.id)
  }
}
