import AppSync
import Foundation
import HoneydoSync

// The task's checklist, as the form shows and changes it. Checking off an item that is saved counts at
// once. The rest waits for the form to be saved.
extension TaskFormModel {
  public var checklist: [TaskDraft.Item] { draft.checklist }

  public func isChecked(_ item: TaskDraft.Item) -> Bool { checks[item.id] ?? item.isChecked }

  public func setChecked(_ item: TaskDraft.Item, _ checked: Bool) {
    guard let task, checks[item.id] != nil else {
      update(item.id) { $0.isChecked = checked }
      return
    }
    do {
      try household.setChecked(item.id, of: task.id, checked)
      checks[item.id] = checked
    } catch {
      failure = error.localizedDescription
    }
  }

  public func text(of id: UUID) -> String {
    draft.checklist.first { $0.id == id }?.text ?? ""
  }

  public func setText(of id: UUID, to text: String) { update(id) { $0.text = text } }

  private func update(_ id: UUID, _ change: (inout TaskDraft.Item) -> Void) {
    guard let index = draft.checklist.firstIndex(where: { $0.id == id }) else { return }
    change(&draft.checklist[index])
  }

  public var canAddItem: Bool { room > 0 }

  private var room: Int { max(0, SyncLimits.checklist - draft.checklist.count) }

  // Adds an empty item at the end, unless one is there already, and returns the one to type in.
  public func addItem() -> UUID? {
    if let last = draft.checklist.last, last.isEmpty { return last.id }
    guard canAddItem else { return nil }
    let item = TaskDraft.Item()
    draft.checklist.append(item)
    return item.id
  }

  // Makes an item of each line that was typed or pasted into one, as many as there is room for, and
  // returns the item to go on typing in. Return starts the next, but ends typing in an empty one.
  public func splitLines(of id: UUID) -> UUID? {
    guard let index = draft.checklist.firstIndex(where: { $0.id == id }) else { return nil }
    let text = draft.checklist[index].text
    var lines = text.split(whereSeparator: \.isNewline).map { TaskDraft.Item(text: String($0)) }
      .filter { !$0.isEmpty }
    guard !lines.isEmpty else {
      draft.checklist[index].text = ""
      return nil
    }
    draft.checklist[index].text = lines.removeFirst().text
    let startsNext = text.last?.isNewline == true
    if startsNext { lines.append(TaskDraft.Item()) }
    let added = lines.prefix(room)
    draft.checklist.insert(contentsOf: added, at: index + 1)
    return added.last?.id ?? (startsNext ? nil : id)
  }

  public func removeItem(_ id: UUID) { draft.checklist.removeAll { $0.id == id } }

  // Moves an item to just before another, or to the end for nil.
  private func moveItem(_ id: UUID, before next: UUID?) {
    guard id != next, let item = draft.checklist.first(where: { $0.id == id }) else { return }
    draft.checklist.removeAll { $0.id == id }
    let place = draft.checklist.firstIndex { $0.id == next }
    draft.checklist.insert(item, at: place ?? draft.checklist.endIndex)
  }

  // Moves the item at this offset to just before the one that is at another, or to the end for one past
  // the last, as a drag reports it.
  public func moveItem(at offsets: IndexSet, to place: Int) {
    let ids = draft.checklist.map(\.id)
    guard let moved = offsets.first else { return }
    moveItem(ids[moved], before: place < ids.count ? ids[place] : nil)
  }

  // The ways an item can move from where it is.
  public func moves(of item: TaskDraft.Item) -> [Move] {
    Move.all(of: item.id, in: draft.checklist.map(\.id))
  }

  public func move(_ item: TaskDraft.Item, _ move: Move) {
    moveItem(item.id, before: move.next(for: item.id, in: draft.checklist.map(\.id)))
  }

  // What keeps the checklist from being saved or from growing, or nil for nothing.
  public var checklistLimit: String? {
    if !draft.hasValidItems {
      return "An item can have up to \(SyncLimits.item.upperBound) characters."
    }
    return canAddItem ? nil : "A checklist can have up to \(SyncLimits.checklist) items."
  }
}
