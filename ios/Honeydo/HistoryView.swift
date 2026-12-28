import HoneydoKit
import HoneydoSync
import SwiftUI

// The form's row that opens the history of a repeating task, or nothing for one that has none.
struct HistoryRow: View {
  let model: TaskFormModel

  var body: some View {
    if let label = model.task?.historyLabel {
      NavigationLink(value: HistoryView.Times(label: label, entries: model.history)) {
        LabeledContent("History") { Text(label).foregroundStyle(.muted) }
      }
    }
  }
}

// Every time a repeating task was done, and every turn that nobody finished, the latest first.
struct HistoryView: View {
  struct Times: Hashable {
    let label: String
    let entries: [HistoryEntry]
  }

  let times: Times

  var body: some View {
    List(times.entries) { HistoryEntryRow(entry: $0) }
      .navigationTitle(times.label)
      .navigationBarTitleDisplayMode(.inline)
  }
}

// A turn's day, the time it was done, and how many of its items were checked off, which unfolds them.
private struct HistoryEntryRow: View {
  let entry: HistoryEntry
  @State private var isUnfolded = false
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    if let count = entry.countLabel {
      VStack(alignment: .leading, spacing: 0) {
        Button {
          isUnfolded.toggle()
        } label: {
          HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
              day.foregroundStyle(Color.primary)
              Text(entry.isFinished ? count : "\(count) · Not finished")
                .font(.subheadline)
                .foregroundStyle(.muted)
              // Beside the day, large text would leave it little room.
              if typeSize.isAccessibilitySize { time }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            if !typeSize.isAccessibilitySize { time }
            Image(systemName: isUnfolded ? "chevron.up" : "chevron.down")
              .imageScale(.small)
              .foregroundStyle(Color.accentColor)
          }
          .frame(minHeight: 44)
          .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(spokenDate)
        .accessibilityValue(
          "\(count) done\(entry.isFinished ? "" : ", not finished"), "
            + (isUnfolded ? "expanded" : "collapsed")
        )
        if isUnfolded {
          ForEach(Array(entry.items.enumerated()), id: \.offset) { _, item in
            HistoryItemRow(item: item)
            // Those of a project's task.
            ForEach(Array(item.items.enumerated()), id: \.offset) { _, item in
              HistoryItemRow(item: item).padding(.leading, 32)
            }
          }
          .padding(.leading, 32)
        }
      }
    } else {
      LabeledContent {
        time
      } label: {
        day
      }
    }
  }

  private var day: Text { Text(entry.date, format: .dateTime.month().day().year()) }

  // A turn that nobody finished has only its day.
  @ViewBuilder private var time: some View {
    if entry.isFinished {
      Text(entry.date, format: .dateTime.hour().minute()).foregroundStyle(.muted)
    }
  }

  private var spokenDate: Text {
    entry.isFinished
      ? Text(entry.date, format: .dateTime.month().day().year().hour().minute()) : day
  }
}

private struct HistoryItemRow: View {
  let item: ItemHistory.Item

  var body: some View {
    ChecklistItemLabel(text: item.text, isChecked: item.isChecked)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(item.text)
      .accessibilityValue(item.isChecked ? "Checked" : "Not checked")
  }
}

extension View {
  // Has a `HistoryRow` in this stack open what it names.
  func historyDestination() -> some View {
    navigationDestination(for: HistoryView.Times.self) { HistoryView(times: $0) }
  }
}
