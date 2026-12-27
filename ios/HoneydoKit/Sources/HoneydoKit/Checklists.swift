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
  // A task's checklist in its order, without an item whose text is still to come.
  var checklist: [ChecklistItem] {
    items(.checklist)
      .filter { $0.value.fields[.text] != nil }
      .sorted {
        ($0.value.string(.position), $0.key.uuidString)
          < ($1.value.string(.position), $1.key.uuidString)
      }
      .map { ChecklistItem(id: $0, text: $1.string(.text), isChecked: $1.bool(.done)) }
  }

  // Its items that are checked off, or nil when it has none.
  var checkedItems: Set<UUID>? {
    let items = items(.checklist)
    return items.isEmpty ? nil : Set(items.filter { $0.value.bool(.done) }.keys)
  }
}

// What the person does to a task's checklist, each of which writes only the items it changes.
extension Household {
  func setChecked(_ item: UUID, of id: UUID, _ checked: Bool) throws {
    try store.edit { edit in
      let record = try held(id, in: edit).record
      guard let held = record.items(.checklist)[item] else { throw Failure.missingItem }
      guard held.bool(.done) != checked else { return }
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
