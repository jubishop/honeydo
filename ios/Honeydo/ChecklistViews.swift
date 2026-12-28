import HoneydoKit
import SwiftUI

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
  // Scrolls an item's row into view.
  let reveal: (UUID) -> Void
  // The item whose text the person is typing.
  @FocusState private var typed: UUID?

  var body: some View {
    Section {
      ForEach(model.checklist) { row($0) }
        // A form never reports what is dropped in a `reorderable()`.
        .onMove { model.moveItem(at: $0, to: $1) }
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
      Button {
        model.setChecked(item, !isChecked)
      } label: {
        CheckCircle(isChecked: isChecked)
          .frame(minWidth: 44, minHeight: 44, alignment: .leading)
          .contentShape(.rect)
      }
      .buttonStyle(.borderless)
      .accessibilityLabel(isChecked ? "Uncheck \(name)" : "Check Off \(name)")
      TextField(
        "Item",
        // `item` is as the row was last drawn, which would take back what was typed since.
        text: Binding(
          get: { model.text(of: item.id) },
          set: { model.setText(of: item.id, to: $0) }
        ),
        axis: .vertical
      )
      .foregroundStyle(isChecked ? .muted : .primary)
      .submitLabel(.next)
      .focused($typed, equals: item.id)
      .onChange(of: item.text) { _, text in
        guard text.contains(where: \.isNewline) else { return }
        typed = model.splitLines(of: item.id)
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
    .onGeometryChange(for: CGFloat.self, of: \.size.height) { _ in
      if typed == item.id { reveal(item.id) }
    }
    // The buttons' height already sets the rows apart.
    .listRowInsets(.vertical, 4)
    .swipeActions(edge: .trailing) {
      Button("Remove", systemImage: "trash", role: .destructive) { model.removeItem(item.id) }
        .tint(.red)
    }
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
