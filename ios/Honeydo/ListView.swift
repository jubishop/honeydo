import HoneydoKit
import SwiftUI

// One person's list, which a control at the top switches between the two people's: its open tasks,
// which a long press picks up to drag on one's own list, and collapsed groups of those that are still
// to start and those that are completed.
struct ListView: View {
  @State private var model: ListModel
  @State private var upcomingExpanded = false
  @State private var completedExpanded = false
  // The task whose notification the person tapped, until the list opens it.
  @Binding private var tapped: UUID?
  private let openSettings: () -> Void

  init(
    model: @autoclosure @escaping () -> ListModel,
    tapped: Binding<UUID?>,
    openSettings: @escaping () -> Void
  ) {
    _model = State(initialValue: model())
    _tapped = tapped
    self.openSettings = openSettings
  }

  var body: some View {
    NavigationStack {
      content
        .navigationTitle("Honeydo")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .topBarLeading) {
            Button("Settings", systemImage: "gear", action: openSettings)
          }
          ToolbarItem(placement: .principal) {
            Picker("List", selection: $model.person) {
              ForEach(model.choices) { choice in
                Text(choice.label).tag(choice.person)
              }
            }
            .pickerStyle(.segmented)
          }
          ToolbarItemGroup(placement: .topBarTrailing) {
            if model.showsOwnList {
              Button("Sort by Due Date", systemImage: "arrow.up.arrow.down") { model.sortByDue() }
                .disabled(!model.canSort)
            }
            Button("New Task", systemImage: "plus") { model.add() }
          }
        }
    }
    .keyboardSafeSheet(item: $model.form) { TaskFormView(model: $0) }
    .keyboardSafeSheet(item: readTask) { TaskReadingView(opened: $0, model: model) }
    .failureAlert($model.failure)
    .onAppear { model.start() }
    .onTimeChange { model.timeChanged() }
    .onChange(of: model.person) {
      upcomingExpanded = false
      completedExpanded = false
    }
    .onChange(of: tapped, initial: true) { _, task in
      guard let task else { return }
      tapped = nil
      model.open(task)
    }
  }

  // The task of the other person's own that is open to read, which closing its sheet clears.
  private var readTask: Binding<TaskItem?> {
    Binding(get: { model.readTask }, set: { if $0 == nil { model.reading = nil } })
  }

  @ViewBuilder private var content: some View {
    if let list = model.list {
      List {
        Section {
          if model.showsOwnList {
            ForEach(list.open) { TaskRow(task: $0, model: model) }
              .reorderable()
          } else {
            ForEach(list.open) { TaskRow(task: $0, model: model) }
          }
        }
        if !list.upcoming.isEmpty {
          Section {
            DisclosureGroup("Upcoming (\(list.upcoming.count))", isExpanded: $upcomingExpanded) {
              ForEach(list.upcoming) { TaskRow(task: $0, model: model) }
            }
          }
        }
        if !list.completed.isEmpty {
          Section {
            DisclosureGroup("Completed (\(list.completed.count))", isExpanded: $completedExpanded) {
              ForEach(list.completed) { task in
                TaskRow(task: task, model: model, showsLastTime: !task.isCompleted)
              }
            }
          }
        }
      }
      .reorderContainer(for: TaskItem.self) { difference in
        guard let task = difference.sources.first else { return }
        switch difference.destination.position {
        case .before(let next): model.move(task, before: next)
        case .end: model.move(task, before: nil)
        }
      }
      .onDragSessionUpdated { session in
        switch session.phase {
        case .initial, .active, .ending: model.setDragging(true)
        case .ended, .dataTransferCompleted: model.setDragging(false)
        @unknown default: break
        }
      }
      .overlay {
        if list.open.isEmpty, list.upcoming.isEmpty, list.completed.isEmpty {
          ContentUnavailableView("No Tasks", systemImage: "checklist")
        }
      }
    }
  }
}

// A task: on one's own list, a circle that completes it or puts it back, then its title, when it is
// due, or until it starts, when it does, whether it repeats, who assigned it, whether it is private,
// and its photo, which opens it.
private struct TaskRow: View {
  let task: TaskItem
  let model: ListModel
  // Whether it stands for the last time that a repeating task was done, and not for the task to do.
  var showsLastTime = false
  @State private var confirmsDeletion = false

  var body: some View {
    // An unchanged list doesn't render again, so the row reads the time each minute, for a task that
    // becomes overdue and a day that ends.
    TimelineView(.everyMinute) { _ in
      HStack(spacing: 4) {
        if access == .manage { circle }
        Button {
          model.open(task)
        } label: {
          HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
              HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(task.title)
                  .foregroundStyle(isDone ? .muted : .primary)
                if task.isPrivate {
                  Image(systemName: "lock.fill")
                    .font(.footnote)
                    .foregroundStyle(.muted)
                }
              }
              if summary != nil || task.repeats != nil {
                // The symbol inside the text would have the audit find that clipped.
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                  if let summary { summary }
                  if task.repeats != nil { Image(systemName: "repeat") }
                }
                .font(.footnote)
                .foregroundStyle(.muted)
              }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            if let photo = task.photo { TaskPhotoThumbnail(photo: photo) }
          }
          .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("task")
        .accessibilityLabel(task.title)
        .accessibilityValue(spokenSummary)
        .accessibilityHint(access == .read ? "Shows its details." : "Opens it to edit.")
        .accessibilityActions {
          ForEach(showsLastTime ? [] : model.moves(of: task), id: \.self) { move in
            Button(title(move)) { model.move(task, move) }
          }
        }
      }
    }
    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
      // What is done stays in the history, and the task itself is in another group.
      if !showsLastTime {
        switch access {
        case .manage: deletion("Delete", systemImage: "trash")
        case .correct: deletion("Withdraw", systemImage: "arrow.uturn.backward")
        case .read: EmptyView()
        }
      }
    }
    .deletionDialog(
      $confirmsDeletion,
      withdraws: access == .correct,
      nextDay: model.nextDay(of: task),
      deleteTurn: { model.deleteTurn(task) },
      delete: { model.delete(task) }
    )
  }

  // Deletes an ordinary task at once, and asks what goes of a repeating one, whose row a destructive
  // button would take away before then.
  @ViewBuilder
  private func deletion(_ title: String, systemImage: String) -> some View {
    if model.nextDay(of: task) == nil {
      Button(title, systemImage: systemImage, role: .destructive) { model.delete(task) }
    } else {
      Button(title, systemImage: systemImage) { confirmsDeletion = true }
        .tint(.red)
    }
  }

  private var access: TaskItem.Access { model.access(to: task) }

  private var isDone: Bool { task.isCompleted || showsLastTime }

  private var circle: some View {
    Button {
      model.setCompleted(task, !isDone)
    } label: {
      Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
        .foregroundStyle(isDone ? Color.accentColor : .muted)
        .imageScale(.large)
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(.rect)
    }
    .buttonStyle(.borderless)
    .accessibilityLabel(isDone ? "Put Back \(task.title)" : "Complete \(task.title)")
  }

  private var isOverdue: Bool { model.isOverdue(task) }

  // "Done" and the day, for the last time that a repeating task was.
  private var lastDone: String? {
    showsLastTime ? model.lastDone(task).map { "Done \($0)" } : nil
  }

  // "Starts" and when, until it does.
  private var starts: String? {
    guard model.isWaiting(task) else { return nil }
    return model.start(task).map { "Starts \($0)" }
  }

  // When it was done, starts, or is due, and who assigned it, or nil for none.
  private var summary: Text? {
    let when = (lastDone ?? starts).map { Text($0) } ?? due
    let assigner = model.assigner(of: task).map { Text("From \($0)") }
    guard let when, let assigner else { return when ?? assigner }
    return Text("\(when) \u{00B7} \(assigner)")
  }

  // When it is due, and how many turns there are to do when missed ones add up.
  private var due: Text? {
    guard let due = model.due(task) else { return nil }
    let text = [due, task.countLabel].compactMap(\.self).joined(separator: " \u{00B7} ")
    return isOverdue ? Text("Overdue: \(text)").foregroundStyle(.danger) : Text(text)
  }

  // The same as VoiceOver reads it, with whether it is private and has a photo.
  private var spokenSummary: String {
    [
      lastDone ?? starts ?? model.due(task).map { "\(isOverdue ? "Overdue:" : "Due") \($0)" },
      showsLastTime ? nil : task.countLabel,
      task.repeats == nil ? nil : "Repeats",
      model.assigner(of: task).map { "From \($0)" },
      task.isPrivate ? "Private" : nil,
      task.photo == nil ? nil : "Has a photo",
    ]
    .compactMap(\.self)
    .joined(separator: ", ")
  }

  private func title(_ move: ListModel.Move) -> String {
    switch move {
    case .up: "Move Up"
    case .down: "Move Down"
    case .toTop: "Move to Top"
    case .toBottom: "Move to Bottom"
    }
  }
}

// A task of the other person's own, which only they can change.
private struct TaskReadingView: View {
  // The task as it opened, which still shows while the sheet closes and the model has none.
  let opened: TaskItem
  let model: ListModel
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    let task = model.readTask ?? opened
    NavigationStack {
      Form {
        Section {
          Text(task.title)
          if !task.note.isEmpty { Text(task.note) }
          if let photo = task.photo { TaskPhotoView(photo: photo) }
          HistoryRow(task: task)
        }
        if task.start != nil || task.due != nil {
          Section {
            if let start = model.start(task) {
              LabeledContent(model.startsLater(task) ? "Starts" : "Started") {
                Text(start).foregroundStyle(.muted)
              }
            }
            if let due = model.due(task) {
              LabeledContent(model.isOverdue(task) ? "Overdue" : "Due") {
                Text([due, task.countLabel].compactMap(\.self).joined(separator: " \u{00B7} "))
                  .foregroundStyle(model.isOverdue(task) ? .danger : .muted)
              }
            }
          } footer: {
            if let repeats = model.repeats(task) { Text(repeats).foregroundStyle(.muted) }
          }
        }
      }
      .historyDestination()
      .navigationTitle("\(model.otherLabel) Task")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close", systemImage: "xmark", role: .close) { dismiss() }
        }
      }
    }
  }
}
