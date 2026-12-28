import AppSync
import AppSyncPhone
import Foundation
import HoneydoSync

// An entry of a repeating task's history: a time that it was done, or a turn that nobody finished, with
// the items that it had then.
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

  mutating func add(_ key: Key, _ checklist: [ChecklistItem]) {
    add(key, checklist.map { Item(text: $0.text, isChecked: $0.isChecked) })
  }
}

extension SyncRecord {
  // What was checked off in each past turn, by a time, or nil when this build can't read what the task
  // holds. A missed turn makes way with no write, so until an edit writes what was checked off for it, that
  // comes from the checks themselves.
  func itemHistory(at now: Date) -> ItemHistory? {
    guard var history = itemHistory else { return nil }
    guard items(.checklist).values.contains(where: { $0.bool(.done) }) else { return history }
    let written = Set(history.keys)
    var start = 0
    for turn in repeats?.missed(from: writtenTurn, by: now) ?? [] {
      guard let end = turn.ends?.milliseconds else { break }
      let checked = checkedItems(from: start, to: end)
      start = end
      if checked.isEmpty { continue }
      if written.contains(.missed(turn.day)) {
        // Some of these can have come from the other phone since it was written.
        history.check(texts(of: checked, before: end), onMissed: turn.day)
      } else {
        history.add(.missed(turn.day), checklist(checked: checked))
      }
    }
    return history
  }

  // The texts of these items, without those reworded since a time, which had another then.
  private func texts(of checked: Set<UUID>, before end: Int) -> [String] {
    items(.checklist)
      .compactMap { id, item in
        guard checked.contains(id), let text = item.fields[.text], text.clock.time < end else {
          return nil
        }
        return item.string(.text)
      }
  }
}

extension Household {
  // Writes what was checked off for the turns missed by a time, before an edit changes the items or checks
  // that tell of it. The write is only just later than the one it adds to, so it loses to any made since
  // that this phone hasn't heard of, such as when the other person checks off the task. When both phones
  // add to the same one, the write that knows of more checks is the later.
  func keepMissedTurns(of record: SyncRecord, by time: Date, in edit: inout RecordEdit) {
    guard let held = record.itemHistory, let history = record.itemHistory(at: time) else { return }
    let added = history.countChecked - held.countChecked
    guard added > 0 else { return }
    let last = record.fields[.itemHistory]?.clock ?? edit.zero
    let clock = SyncClock(time: last.time, counter: last.counter + added, phone: edit.phone)
    edit.write(.task, record.id, [.itemHistory: history.value], clock: clock)
  }
}
