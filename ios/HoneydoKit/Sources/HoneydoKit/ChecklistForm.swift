import AppSync
import Foundation
import HoneydoSync

// The task's checklist, as the form shows and changes it. Checking off an item that is saved counts at
// once. The rest waits for the form to be saved.
extension TaskFormModel {
  public var checklist: [TaskDraft.Item] { draft.checklist }

  // Whether its items can be checked off, which nothing in a template can.
  public var canCheck: Bool { !isTemplate && !isInTemplate }

  public func isChecked(_ item: TaskDraft.Item) -> Bool { checks[item.id] ?? item.isChecked }

  public func setChecked(_ item: TaskDraft.Item, _ checked: Bool) {
    guard canCheck else { return }
    guard let task, checks[item.id] != nil else {
      guard let index = draft.checklist.firstIndex(where: { $0.id == item.id }) else { return }
      draft.checklist[index].isChecked = checked
      return
    }
    do {
      try household.setChecked(item.id, of: task.id, checked)
      checks[item.id] = checked
    } catch {
      failure = error.localizedDescription
    }
  }

  // The text in a row, and what the person types there.
  public func text(inRow row: UUID) -> String {
    draft.checklist.first { $0.row == row }?.text ?? ""
  }

  public func setText(inRow row: UUID, to text: String) {
    guard let index = draft.checklist.firstIndex(where: { $0.row == row }) else { return }
    draft.checklist[index].text = text
  }

  public var canAddItem: Bool { room > 0 }

  private var room: Int { max(0, SyncLimits.checklist - draft.checklist.count) }

  // Adds an empty item at the end, unless one is there already, and returns the row to type in.
  public func addItem() -> UUID? {
    if let last = draft.checklist.last, last.isEmpty { return last.row }
    guard canAddItem else { return nil }
    let item = TaskDraft.Item()
    draft.checklist.append(item)
    return item.row
  }

  // Makes an item of each line that a row holds up to the cursor once Return or a paste changed it, as many
  // as there is room for. The last of them goes on with the rest, which followed the cursor. Return starts
  // the next, but ends typing in an empty one. The last item takes the row, which keeps the keyboard, since
  // moving that to another row would lose the letters typed meanwhile. Returns whether to go on typing.
  public func splitLines(_ text: String, before rest: String = "", inRow row: UUID) -> Bool {
    guard let index = draft.checklist.firstIndex(where: { $0.row == row }) else { return false }
    let all = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
      .map { TaskDraft.Item(text: String($0)) }
    var lines = all.filter { !$0.isEmpty }
    guard !lines.isEmpty else {
      draft.checklist[index].text = rest
      return !draft.checklist[index].isEmpty
    }
    let startsNext = all.last?.isEmpty == true
    if startsNext { lines.append(TaskDraft.Item()) }
    lines = Array(lines.prefix(room + 1))
    lines[lines.count - 1].text += rest
    draft.checklist[index].text = lines.removeFirst().text
    guard !lines.isEmpty else { return !startsNext }
    draft.checklist[index].row = UUID()
    lines[lines.count - 1].row = row
    draft.checklist.insert(contentsOf: lines, at: index + 1)
    return true
  }

  public func removeItem(_ id: UUID) { draft.checklist.removeAll { $0.id == id } }

  // Moves an item to just before another, or to the end for nil.
  private func moveItem(_ id: UUID, before next: UUID?) {
    guard id != next, let item = draft.checklist.first(where: { $0.id == id }) else { return }
    draft.checklist.removeAll { $0.id == id }
    let place = draft.checklist.firstIndex { $0.id == next }
    draft.checklist.insert(item, at: place ?? draft.checklist.endIndex)
  }

  // Moves an item as a drag reports it. SwiftUI can mix up the texts of rows after it moves one, but not
  // after it replaces some, so those that the item passed take new rows. When one of them is being typed
  // in, its row has to stay for the keyboard to, so the item takes a new row instead, which fades in.
  public func moveItem(at offsets: IndexSet, to place: Int, typingIn typed: UUID?) {
    let old = draft.checklist
    guard let (id, next) = Move.drag(from: offsets, to: place, in: old.map(\.id)) else { return }
    moveItem(id, before: next)
    let changed = old.indices.filter { draft.checklist[$0].id != old[$0].id }
    let passesTyped = changed.contains {
      draft.checklist[$0].id != id && draft.checklist[$0].row == typed
    }
    for index in changed where (draft.checklist[index].id == id) == passesTyped {
      draft.checklist[index].row = UUID()
    }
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
