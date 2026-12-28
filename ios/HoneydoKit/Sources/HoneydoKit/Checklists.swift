import AppSync
import AppSyncPhone
import Foundation
import HoneydoSync

// An item of a task's checklist.
public struct ChecklistItem: Identifiable, Hashable, Sendable {
  public let id: UUID
  public let text: String
  public let isChecked: Bool
}

extension SyncRecord {
  // A task's checklist in its order at a time, without an item whose text is still to come.
  func checklist(at now: Date) -> [ChecklistItem] {
    checklist(checked: checkedItems(at: now) ?? [])
  }

  // The same, with these of its items checked off.
  func checklist(checked: Set<UUID>) -> [ChecklistItem] {
    items(.checklist)
      .filter { $0.value.fields[.text] != nil }
      .sorted {
        ($0.value.string(.position), $0.key.uuidString)
          < ($1.value.string(.position), $1.key.uuidString)
      }
      .map { ChecklistItem(id: $0, text: $1.string(.text), isChecked: checked.contains($0)) }
  }

  // Its items that are checked off for the turn it is on at a time, or nil when it has none. A missed
  // turn makes way with no write to uncheck them, so a check from before then no longer counts.
  func checkedItems(at now: Date) -> Set<UUID>? {
    let checked = checkedItems(from: 0, to: .max)
    guard !checked.isEmpty else { return items(.checklist).isEmpty ? nil : [] }
    guard let start = tookOver(at: now)?.milliseconds else { return checked }
    return checkedItems(from: start, to: .max)
  }

  // Its items that were last checked off at a time from `start` until `end`, and not unchecked since.
  func checkedItems(from start: Int, to end: Int) -> Set<UUID> {
    let checked = items(.checklist)
      .filter { _, item in
        guard item.bool(.done), let time = item.fields[.done]?.clock.time else { return false }
        return time >= start && time < end
      }
    return Set(checked.keys)
  }
}

// What the person does to a task's checklist, each of which writes only the items it changes.
extension Household {
  func setChecked(_ item: UUID, of id: UUID, _ checked: Bool) throws {
    try store.edit { edit in
      let record = try held(id, in: edit).record
      guard record.items(.checklist)[item] != nil else { throw Failure.missingItem }
      guard record.checkedItems(at: now)?.contains(item) != checked else { return }
      keepMissedTurns(of: record, by: now, in: &edit)
      edit.write(.task, id, .checklist, item: item, [.done: .bool(checked)])
    }
  }

  // Leaves only these of a task's items checked. It writes them all, since another phone may have checked
  // one off that this phone hasn't heard of.
  func check(only checked: Set<UUID>, of record: SyncRecord, in edit: inout RecordEdit) {
    for item in record.items(.checklist).keys {
      let isChecked = FieldValue.bool(checked.contains(item))
      edit.write(.task, record.id, .checklist, item: item, [.done: isChecked])
    }
  }

  // Unchecks a task's items as of when the turn it is on took over from a missed one, for an edit that
  // writes that turn's dates. Every check from before then goes, even one that this phone hasn't heard of,
  // and those made since stay.
  func uncheck(_ record: SyncRecord, asOf start: Date, in edit: inout RecordEdit) {
    let clock = SyncClock(time: start.milliseconds, counter: 0, phone: edit.phone)
    for item in record.items(.checklist).keys {
      edit.write(.task, record.id, .checklist, item: item, [.done: .bool(false)], clock: clock)
    }
  }

  // Writes what the person changed of a checklist in the form, which opened with `original`, to a task
  // as the phone holds it now. An item that another phone removed meanwhile stays gone.
  func write(
    _ draft: [TaskDraft.Item],
    over original: [TaskDraft.Item],
    to record: SyncRecord,
    in edit: inout RecordEdit
  ) {
    let texts = Dictionary(uniqueKeysWithValues: original.map { ($0.id, $0.text) })
    let kept = Set(draft.map(\.id))
    var held = record.items(.checklist)
    for id in held.keys where texts[id] != nil && !kept.contains(id) {
      edit.remove(.task, record.id, .checklist, item: id)
      held[id] = nil
    }
    let draft = draft.filter { texts[$0.id] == nil || held[$0.id] != nil }
    for item in draft where item.text != texts[item.id] {
      var values: [FieldName: FieldValue] = [.text: .string(item.text)]
      if item.isChecked { values[.done] = .bool(true) }
      edit.write(.task, record.id, .checklist, item: item.id, values)
    }

    // The fewest that the person must have added or moved to get this order.
    let changes = draft.map(\.id).difference(from: original.map(\.id).filter { held[$0] != nil })
    let placed = Set(
      changes.insertions.map { change in
        switch change {
        case .insert(_, let id, _), .remove(_, let id, _): id
        }
      }
    )
    guard !placed.isEmpty else { return }
    let positions = held.mapValues { $0.string(.position) }
    var order = positions.sorted { ($0.value, $0.key.uuidString) < ($1.value, $1.key.uuidString) }
      .map(\.key)
    // Each goes before the one it is before in the form, so what goes last comes after any that another
    // phone added there.
    var next: UUID?
    for id in draft.map(\.id).reversed() {
      if placed.contains(id) {
        order.removeAll { $0 == id }
        order.insert(id, at: order.firstIndex { $0 == next } ?? order.endIndex)
      }
      next = id
    }
    var random = SystemRandomNumberGenerator()
    let keys = Position.placing(
      placed,
      in: order,
      among: positions,
      at: edit.clock.time,
      using: &random
    )
    for (id, key) in keys {
      edit.write(.task, record.id, .checklist, item: id, [.position: .string(key)])
    }
  }
}
