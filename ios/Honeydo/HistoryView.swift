import HoneydoKit
import SwiftUI

// The row that opens every time a repeating task was done, or nothing for one that never was.
struct HistoryRow: View {
  let task: TaskItem

  var body: some View {
    if let label = task.timesDoneLabel {
      NavigationLink(value: HistoryView.Times(label: label, dates: task.datesDone)) {
        LabeledContent("History") { Text(label).foregroundStyle(.muted) }
      }
    }
  }
}

// Every time a repeating task was done, the latest first.
struct HistoryView: View {
  struct Times: Hashable {
    let label: String
    let dates: [Date]
  }

  let times: Times

  var body: some View {
    List(times.dates.indices, id: \.self) { index in
      let date = times.dates[index]
      LabeledContent {
        Text(date, format: .dateTime.hour().minute()).foregroundStyle(.muted)
      } label: {
        Text(date, format: .dateTime.month().day().year())
      }
    }
    .navigationTitle(times.label)
    .navigationBarTitleDisplayMode(.inline)
  }
}

extension View {
  // Has a `HistoryRow` in this stack open what it names.
  func historyDestination() -> some View {
    navigationDestination(for: HistoryView.Times.self) { HistoryView(times: $0) }
  }
}
