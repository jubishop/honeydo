import AppSync
import AppSyncPhone
import Foundation
import HoneydoSync

// An entry of a repeating task's history: a time that it was done, or a turn that nobody finished, with
// the items that it had then or, for a project, its tasks and theirs.
public struct HistoryEntry: Identifiable, Hashable, Sendable {
  // Its place in the history.
  public let id: Int
  // When the turn was done, or for one that nobody finished, the start of its day.
  public let date: Date
  public let isFinished: Bool
  // None for a task without a checklist, or done by a build that kept none.
  public let items: [ItemHistory.Item]

  // How many of the items were checked off, such as "3 of 4", or nil without any.
  public var countLabel: String? {
    items.isEmpty ? nil : "\(items.count(where: \.isChecked)) of \(items.count)"
  }
}

extension TaskItem {
  // Each time it was done, and each turn that made way for the next with something checked off, the
  // latest first. The latter come at the end of their day.
  func history(in calendar: Calendar) -> [HistoryEntry] {
    var items: [Int: [ItemHistory.Item]] = [:]
    var entries: [(end: Date, date: Date, isFinished: Bool, items: [ItemHistory.Item])] = []
    for turn in itemHistory.turns {
      switch turn.key {
      // One that an older build put back is no longer among the times.
      case .done(let time): items[time] = turn.items
      case .missed(let day):
        let end = day.adding(days: 1).start(in: calendar)
        entries.append((end, day.start(in: calendar), false, turn.items))
      }
    }
    entries += timesDone.map { time in
      let date = Date(milliseconds: time)
      return (date, date, true, items[time] ?? [])
    }
    return entries.sorted { $0.end > $1.end }.enumerated()
      .map { index, entry in
        HistoryEntry(
          id: index,
          date: entry.date,
          isFinished: entry.isFinished,
          items: entry.items
        )
      }
  }

  // How many times it was done, or nil when it has no history.
  public var historyLabel: String? {
    timesDoneLabel ?? (itemHistory.hasMissed ? "Done 0 times" : nil)
  }
}

extension ItemHistory {
  fileprivate var hasMissed: Bool {
    keys.contains { key in
      if case .missed = key { true } else { false }
    }
  }
}

extension Household {
  // Writes what was checked off for the turns missed by a time, before an edit changes what tells of it. A
  // task in a project goes by the project's turns, and so do that project's other tasks. The write is only
  // just later than the one it adds to, so it loses to any made since that this phone hasn't heard of, such
  // as when the other person checks off the task. When both phones add to the same one, the write that knows
  // of more checks is the later.
  func keepMissedTurns(of held: HeldTask, by time: Date, in edit: inout RecordEdit) throws {
    var turned = held
    if let project = held.project {
      guard let whole = try fetchTask(project.id, in: edit.db) else { return }
      turned = whole
    }
    let record = turned.record
    guard let written = turned.writtenHistory, let history = turned.itemHistory(at: time) else {
      return
    }
    let added = history.countChecked - written.countChecked
    if added > 0 { write(history, of: record, laterBy: added * Self.checkWeight, in: &edit) }
  }

  // How much later each check that it adds makes a write: by more than all the tasks that the other phone can
  // permanently delete meanwhile, each of which makes one later by 1. Nothing else would tell of the turn, while a task
  // that is gone is left out of any history.
  private static let checkWeight = 1_000

  // Writes a history only just later than the one that the record holds, by this much of its clock's counter.
  func write(
    _ history: ItemHistory,
    of record: SyncRecord,
    laterBy count: Int,
    in edit: inout RecordEdit
  ) {
    let last = record.fields[.itemHistory]?.clock ?? edit.zero
    let clock = SyncClock(time: last.time, counter: last.counter + count, phone: edit.phone)
    edit.write(.task, record.id, [.itemHistory: history.value], clock: clock)
  }
}
