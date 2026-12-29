import AppSync
import Foundation
import HoneydoSync
import Testing

struct ProjectTests {
  private static let garden = uuid("7A000000-0000-4000-8000-000000000001")
  private static let seeds = uuid("7A000000-0000-4000-8000-000000000002")

  private static func task(_ values: [FieldName: FieldValue], at minute: Int = 0) -> SyncRecord {
    let clock = SyncClock(time: time(minute), counter: 0, phone: Install.owners.id)
    return SyncRecord(
      type: .task,
      id: seeds,
      fields: values.mapValues { SyncField($0, clock: clock) }
    )
  }

  // As when one person gives a task a date while the other moves it into a project. The server goes by
  // these to notify and to count what is due.
  @Test func aTaskInAProjectHasNoDates() throws {
    let rule = RepeatRule(every: 1, .schedule(.any, missed: .move), zone: "America/Los_Angeles")
    let dates: [FieldName: FieldValue] = [
      .start: .integer(time(5)), .due: .integer(time(10)), .notifyAt: .integer(time(15)),
      .repeats: rule.value,
    ]
    let loose = Self.task(dates)
    #expect(loose.writtenTurn.due == .time(time(10)) && loose.repeats == rule)
    for project in [FieldValue.id(Self.garden), .null] {
      let task = Self.task(dates.merging([.project: project]) { $1 })
      #expect((task.projectID == nil) == (project == .null))
      #expect(task.writtenTurn == (project == .null ? loose.writtenTurn : Turn()))
      #expect(task.repeats == (project == .null ? rule : nil))
    }
    // A project keeps its own, and is in no other.
    let project = Self.task(
      dates.merging([.project: .id(Self.garden), .isProject: .bool(true)]) { $1 }
    )
    #expect(project.isProject && project.projectID == nil && project.repeats == rule)
  }

  // The tasks count only with the deletion that named them.
  @Test func namesTheTasksThatWentWithIt() {
    let deletion: [FieldName: FieldValue] = [
      .deleted: .bool(true), .deletedTasks: .ids([Self.garden]),
    ]
    var project = Self.task(deletion)
    #expect(project.tasksDeletedAlong == [Self.garden])
    // An older build puts it back, and later deletes it again.
    for (minute, isDeleted) in [(1, false), (2, true)] {
      project.merge(Self.task([.deleted: .bool(isDeleted)], at: minute).fields)
      #expect(project.tasksDeletedAlong.isEmpty)
    }
    project.merge(Self.task(deletion, at: 3).fields)
    #expect(project.tasksDeletedAlong == [Self.garden])
  }

  @Test func keepsTheChecksOfTheLastTenTurns() throws {
    var checks = TurnChecks()
    #expect(TurnChecks(checks.value) == checks)
    checks.add(time(0), completedAt: time(-1), completer: .second, checked: [Self.garden])
    for turn in 1...10 {
      let completedAt = turn.isMultiple(of: 2) ? time(turn) : nil
      checks.add(time(turn), completedAt: completedAt, completer: nil, checked: [Self.seeds])
    }
    checks = try #require(TurnChecks(checks.value))
    #expect(checks[time(0)] == nil)
    #expect(checks[time(1)]?.completedAt == nil && checks[time(2)]?.completedAt == time(2))
    #expect(checks[time(2)]?.checked == [Self.seeds])
    checks.add(time(11), completedAt: time(9), completer: .owner, checked: [])
    checks = try #require(TurnChecks(checks.value))
    #expect(checks[time(11)]?.completer == .owner)
    checks.remove(time(11))
    #expect(checks[time(11)] == nil && checks[time(10)] != nil)
  }

  // Those that nobody did leave the ones that putting the project back restores, and it never finds them.
  @Test func keepsTheTurnsThatNobodyDidApart() throws {
    var checks = TurnChecks()
    for turn in 1...10 {
      checks.add(time(turn), completedAt: time(turn), completer: .second, checked: [])
    }
    let done = checks
    for turn in 11...21 { checks.pass(time(turn), completedAt: time(turn - 1), completer: .owner) }
    checks = try #require(TurnChecks(checks.value))
    #expect(checks.turns == done.turns && checks[time(12)] == nil)
    let passed = checks.ended.dropFirst(10)
    #expect(passed.map(\.done) == (12...21).map { time($0) })
    #expect(passed.allSatisfy { $0.completer == .owner && $0.completedAt == $0.done - 60_000 })

    // A build from before them keeps only the rest.
    guard case .object(var members) = checks.value else {
      Issue.record("Not an object")
      return
    }
    members["passed"] = nil
    #expect(TurnChecks(.object(members)) == done)
  }
}
