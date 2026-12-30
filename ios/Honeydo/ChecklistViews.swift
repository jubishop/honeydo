import HoneydoKit
import SwiftUI
import UIKit

// How many of a task's items are checked off, on its row, which unfolds them.
struct ChecklistCount: View {
  let task: TaskItem
  let label: String
  let model: ListModel

  var body: some View {
    let isUnfolded = model.isUnfolded(task)
    Button {
      model.toggleChecklist(of: task)
    } label: {
      HStack(spacing: 4) {
        Text(label)
        Image(systemName: isUnfolded ? "chevron.up" : "chevron.down").imageScale(.small)
      }
      .font(.subheadline)
      .foregroundStyle(Color.accentColor)
      .frame(minWidth: 44, minHeight: 44)
      .contentShape(.rect)
      // The row grows at once, and the button would slide into place after it.
      .animation(nil, value: isUnfolded)
    }
    .buttonStyle(.borderless)
    .accessibilityLabel("Checklist of \(task.title)")
    .accessibilityValue("\(label) done, \(isUnfolded ? "expanded" : "collapsed")")
  }
}

// An item of an unfolded checklist, which a tap checks off or unchecks.
struct ChecklistItemRow: View {
  let item: ChecklistItem
  let check: (Bool) -> Void

  var body: some View {
    Button {
      check(!item.isChecked)
    } label: {
      ChecklistItemLabel(text: item.text, isChecked: item.isChecked).contentShape(.rect)
    }
    .buttonStyle(.borderless)
    .accessibilityIdentifier("checklist item")
    .accessibilityLabel(item.text)
    .accessibilityValue(item.isChecked ? "Checked" : "Not checked")
  }
}

// An item's text beside a circle that shows whether it is checked off.
struct ChecklistItemLabel: View {
  let text: String
  let isChecked: Bool

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 12) {
      CheckCircle(isChecked: isChecked)
      Text(text)
        .multilineTextAlignment(.leading)
        .foregroundStyle(isChecked ? .muted : .primary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .frame(minHeight: 44)
  }
}

// The form's checklist, whose items a long press on the handle picks up to drag.
struct ChecklistSection: View {
  let model: TaskFormModel
  // Scrolls a row into view.
  let reveal: (UUID) -> Void
  // The row that the person is typing in.
  @FocusState private var typed: UUID?
  // The rows that might not fit above the keyboard along with Add Item.
  @State private var tallRows: Set<UUID> = []
  private static let addButton = UUID()

  var body: some View {
    Section {
      ForEach(model.checklist, id: \.row) { row($0) }
        // A form never reports what is dropped in a `reorderable()`.
        .onMove { model.moveItem(at: $0, to: $1, typingIn: typed) }
      if model.canAddItem {
        Button {
          typed = model.addItem()
        } label: {
          // A label's text would have the audit find it clipped.
          HStack(spacing: 8) {
            Image(systemName: "plus").accessibilityHidden(true)
            Text("Add Item")
          }
        }
        .id(Self.addButton)
      }
    } header: {
      Text("Checklist").foregroundStyle(.muted)
    } footer: {
      if let limit = model.checklistLimit { Text(limit).foregroundStyle(.muted) }
    }
  }

  private func row(_ item: TaskDraft.Item) -> some View {
    let isChecked = model.isChecked(item)
    let name = item.text.isEmpty ? "Item" : item.text
    return HStack(spacing: 0) {
      if model.canCheck {
        Button {
          model.setChecked(item, !isChecked)
        } label: {
          CheckCircle(isChecked: isChecked)
            .frame(minWidth: 44, minHeight: 44, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(isChecked ? "Uncheck \(name)" : "Check Off \(name)")
      } else {
        // The circle of a template's own row.
        Image(systemName: "circle.dashed")
          .foregroundStyle(.muted)
          .imageScale(.large)
          .frame(minWidth: 44, minHeight: 44, alignment: .leading)
          .accessibilityHidden(true)
      }
      TextField(
        "Item",
        // `item` is as the row was last drawn, which would take back what was typed since.
        text: Binding(
          get: { model.text(inRow: item.row) },
          set: { model.setText(inRow: item.row, to: $0) }
        ),
        axis: .vertical
      )
      .foregroundStyle(isChecked ? .muted : .primary)
      .submitLabel(.next)
      .focused($typed, equals: item.row)
      // This comes with the key itself. `onChange` comes later, when changing the text would mix up the
      // letters typed since. Every row hears of every field, and text can be dropped on one besides the one
      // being typed in, so each row knows its own by the text. No other item holds a line break.
      .onReceive(
        NotificationCenter.default.publisher(for: UITextView.textDidChangeNotification)
      ) { change in
        guard let field = change.object as? UITextView, field.text.contains(where: \.isNewline),
          field.text == model.text(inRow: item.row)
        else { return }
        let (text, rest) = field.atCursor
        if !model.splitLines(text, before: rest, inRow: item.row) { typed = nil }
        field.keep(model.text(inRow: item.row), before: rest)
      }
      .accessibilityLabel("Item")
      .accessibilityActions {
        ForEach(model.moves(of: item), id: \.self) { move in
          Button(move.label) { model.move(item, move) }
        }
      }
      Image(systemName: "line.3.horizontal")
        .foregroundStyle(.muted)
        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
        .contentShape(.rect)
        .accessibilityHidden(true)
    }
    // A text that wraps while it is typed would grow beneath the keyboard.
    .onGeometryChange(for: CGSize.self, of: \.size) { size in
      // At up to half its width, a row fits with Add Item on every iPhone, at every text size.
      if size.height > size.width / 2 {
        tallRows.insert(item.row)
      } else {
        tallRows.remove(item.row)
      }
      keepAboveKeyboard(item)
    }
    // So would one that Return moves down, once the list has the item it left above.
    .onChange(of: model.checklist.count) { old, new in
      if new > old { keepAboveKeyboard(item) }
    }
    // iOS itself scrolls no further than the cursor, which scrolling to the end of a tall item could take
    // out of sight.
    .onReceive(
      NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)
    ) { _ in
      if !tallRows.contains(item.row) { withAnimation { keepAboveKeyboard(item) } }
    }
    // The buttons' height already sets the rows apart.
    .listRowInsets(.vertical, 4)
    .swipeActions(edge: .trailing) {
      Button("Remove", systemImage: "trash", role: .destructive) { model.removeItem(item.id) }
        .tint(.red)
    }
  }

  // Scrolls to the item being typed in, and for the last one to Add Item beneath it. iOS scrolls the form
  // while an item is held near the keyboard, so one dragged to the end would have nowhere to drop.
  private func keepAboveKeyboard(_ item: TaskDraft.Item) {
    guard typed == item.row else { return }
    let isLast = model.canAddItem && item.row == model.checklist.last?.row
    reveal(isLast && !tallRows.contains(item.row) ? Self.addButton : item.row)
  }
}

extension UITextView {
  // What it holds up to the cursor, which comes after what was just typed or pasted, and the rest, which
  // is never more than one line.
  fileprivate var atCursor: (text: String, rest: String) {
    let all = text as NSString
    let newline = all.rangeOfCharacter(from: .newlines, options: .backwards)
    let start = newline.location == NSNotFound ? 0 : newline.upperBound
    let place = max(start, selectedRange.upperBound)
    return (all.substring(to: place), all.substring(from: place))
  }

  // Keeps only the last line, which ends in `rest`, once those before it are items of their own. It
  // changes the text as typing does, which SwiftUI's field follows at once. Undo can't bring them back.
  fileprivate func keep(_ line: String, before rest: String) {
    guard let all = textRange(from: beginningOfDocument, to: endOfDocument) else { return }
    replace(all, withText: line)
    undoManager?.removeAllActions()
    putCursor(before: rest)
    // Once this returns, a paste puts the cursor back where it began.
    Task { putCursor(before: rest) }
  }

  private func putCursor(before rest: String) {
    guard let place = position(from: endOfDocument, offset: -rest.utf16.count) else { return }
    selectedTextRange = textRange(from: place, to: place)
  }
}

private struct CheckCircle: View {
  let isChecked: Bool

  var body: some View {
    Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
      .foregroundStyle(isChecked ? Color.accentColor : .muted)
      .imageScale(.large)
  }
}
