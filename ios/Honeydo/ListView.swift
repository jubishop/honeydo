import HoneydoKit
import SwiftUI
import UniformTypeIdentifiers

// One person's list, whose title opens a menu that switches between the two people's: its open tasks,
// which a long press picks up to drag, and collapsed groups of those that are still to start, those that
// are completed, and those deleted lately.
struct ListView: View {
  @State private var model: ListModel
  @State private var upcomingExpanded = false
  @State private var completedExpanded = false
  @State private var deletedExpanded = false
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
        .navigationTitle(model.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .topBarLeading) {
            Button("Settings", systemImage: "gear", action: openSettings)
          }
          ToolbarItem(placement: .principal) { title }
          ToolbarItemGroup(placement: .topBarTrailing) {
            Button("Sort by Due Date", systemImage: "arrow.up.arrow.down") { model.sortByDue() }
              .disabled(!model.canSort)
            Button("New Task", systemImage: "plus") { model.add() }
          }
        }
    }
    .keyboardSafeSheet(item: $model.form) { TaskFormView(model: $0) }
    .failureAlert($model.failure)
    .onAppear { model.start() }
    .onTimeChange { model.timeChanged() }
    .onChange(of: model.person) {
      upcomingExpanded = false
      completedExpanded = false
      deletedExpanded = false
    }
    .onChange(of: tapped, initial: true) { _, task in
      guard let task else { return }
      tapped = nil
      model.open(task)
    }
  }

  // The name of the list that shows, which opens a menu of both. The bar's own title menu would make room
  // for a long name by moving the buttons beside it into another menu, and often doesn't tell VoiceOver
  // that it opens one.
  private var title: some View {
    Menu {
      Picker("List", selection: $model.person) {
        ForEach(model.titles) { choice in
          Text(choice.label).tag(choice.person)
        }
      }
      .pickerStyle(.inline)
    } label: {
      HStack(spacing: 4) {
        Text(model.title).font(.headline).lineLimit(1)
        Image(systemName: "chevron.down").font(.caption)
      }
      .padding(.horizontal, 14)
      .frame(minHeight: 44)
      .glassEffect(.regular.interactive(), in: .capsule)
    }
    // In the default style, a long name isn't cut short, and runs beneath the buttons beside it.
    .menuStyle(.button)
    .buttonStyle(.plain)
  }

  @ViewBuilder private var content: some View {
    if let list = model.list {
      List {
        Section {
          ForEach(list.open) { task in
            // Only a draggable row tells the list below that a drag starts and ends.
            TaskRow(task: task, model: model).draggable(DraggedTask(id: task.id))
          }
          // `reorderable()` now and then reports the place before the last that a drag passed, when an
          // unfolded checklist makes that one's row tall.
          .onMove { model.moveTask(at: $0, to: $1) }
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
        if !list.deleted.isEmpty {
          Section {
            DisclosureGroup(
              "Recently Deleted (\(list.deleted.count))",
              isExpanded: $deletedExpanded
            ) {
              ForEach(list.deleted) { DeletedTaskRow(task: $0, model: model) }
            }
          }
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
        if list.open.isEmpty, list.upcoming.isEmpty, list.completed.isEmpty, list.deleted.isEmpty {
          ContentUnavailableView("No Tasks", systemImage: "checklist")
        }
      }
    }
  }
}

// What a drag of a task carries, which nothing outside this app can take.
private struct DraggedTask: Codable, Transferable {
  let id: UUID

  static var transferRepresentation: some TransferRepresentation {
    CodableRepresentation(contentType: .data).visibility(.ownProcess)
  }
}

// A task: a circle that completes it or puts it back, then its title, when it is due, or until it
// starts, when it does, whether it repeats, who did it and who assigned it, whether it is private, and
// its photo, which opens it, and how many items of its checklist are checked off, which unfolds them. They
// are part of the row, so they move with the task and nothing can be dropped among them.
private struct TaskRow: View {
  let task: TaskItem
  let model: ListModel
  // Whether it stands for the last time that a repeating task was done, and not for the task to do.
  var showsLastTime = false
  @State private var question: DeletionQuestion?
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    // An unchanged list doesn't render again, so the row reads the time each minute, for a task that
    // becomes overdue and a day that ends.
    TimelineView(.everyMinute) { _ in
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 4) {
          circle
          // Beside the count, large text would leave the title little room.
          if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 0) {
              details
              count
            }
          } else {
            details
            count
          }
        }
        if checklistLabel != nil, model.isUnfolded(task) {
          ForEach(task.checklist) { item in
            ChecklistItemRow(item: item) { model.setChecked(item, of: task, $0) }
          }
          .padding(.leading, 48)
        }
      }
    }
    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
      // What is done stays in the history, and the task itself is in another group.
      if !showsLastTime { deletion }
    }
    .deletionAlert(
      $question,
      deleteTurn: { model.deleteTurn(task) },
      delete: { model.delete(task) }
    )
  }

  private var details: some View {
    Button {
      model.open(task)
    } label: {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          TaskTitle(title: task.title, isPrivate: task.isPrivate, isMuted: isDone)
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
    .accessibilityHint("Opens it to edit.")
    .accessibilityActions {
      ForEach(showsLastTime ? [] : model.moves(of: task), id: \.self) { move in
        Button(move.label) { model.move(task, move) }
      }
    }
  }

  // What is done of a repeating task has no checks of its own, since they are its next turn's.
  private var checklistLabel: String? { showsLastTime ? nil : task.checklistLabel }

  @ViewBuilder private var count: some View {
    if let checklistLabel { ChecklistCount(task: task, label: checklistLabel, model: model) }
  }

  // Asks first. A destructive button would take the row away before the answer.
  private var deletion: some View {
    Button("Delete", systemImage: "trash") { question = model.deletion(of: task) }
      .tint(.red)
  }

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

  // "Done" and the day, for the last time that a repeating task was, and who did it when that wasn't the
  // list's person.
  private var lastDone: String? {
    guard showsLastTime, let day = model.lastDone(task) else { return nil }
    return ["Done \(day)", completer].compactMap(\.self).joined(separator: " ")
  }

  // "Done" and who did it, for a completed task that wasn't done by the list's person.
  private var doneBy: String? { task.isCompleted ? completer.map { "Done \($0)" } : nil }

  private var completer: String? { model.completer(of: task).map { "by \($0)" } }

  // "Starts" and when, until it does.
  private var starts: String? {
    guard model.isWaiting(task) else { return nil }
    return model.start(task).map { "Starts \($0)" }
  }

  // When it was done, starts, or is due, who did it, and who assigned it, or nil for none.
  private var summary: Text? {
    let when = (lastDone ?? starts).map { Text($0) } ?? due
    let people = [doneBy, model.assigner(of: task).map { "From \($0)" }].compactMap(\.self)
      .joined(separator: " \u{00B7} ")
    guard let when, !people.isEmpty else { return when ?? (people.isEmpty ? nil : Text(people)) }
    return Text("\(when) \u{00B7} \(people)")
  }

  // When it is due, and how many turns there are to do when missed ones add up, or nil for neither.
  private var due: Text? {
    guard let text = model.dueAndCount(task) else { return nil }
    return isOverdue ? Text("Overdue: \(text)").foregroundStyle(.danger) : Text(text)
  }

  // The same as VoiceOver reads it, with whether it is private and has a photo.
  private var spokenSummary: String {
    [
      lastDone ?? starts ?? model.due(task).map { "\(isOverdue ? "Overdue:" : "Due") \($0)" },
      showsLastTime ? nil : task.countLabel,
      task.repeats == nil ? nil : "Repeats",
      doneBy,
      model.assigner(of: task).map { "From \($0)" },
      task.isPrivate ? "Private" : nil,
      task.photo == nil ? nil : "Has a photo",
    ]
    .compactMap(\.self)
    .joined(separator: ", ")
  }
}

// A deleted task: an arrow that puts it back, then its title, whether it is private, who deleted it, and
// how long it can be put back. Nothing opens it.
private struct DeletedTaskRow: View {
  let task: DeletedTask
  let model: ListModel

  var body: some View {
    // As in the other rows, for a day that ends.
    TimelineView(.everyMinute) { _ in
      HStack(spacing: 4) {
        Button(action: restore) {
          Image(systemName: "arrow.uturn.backward")
            .foregroundStyle(Color.accentColor)
            .imageScale(.large)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Put Back \(task.title)")
        VStack(alignment: .leading, spacing: 2) {
          TaskTitle(title: task.title, isPrivate: task.isPrivate, isMuted: true)
          Text(summary.joined(separator: " \u{00B7} "))
            .font(.footnote)
            .foregroundStyle(.muted)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("deleted task")
        .accessibilityLabel(task.title)
        .accessibilityValue(
          (summary + (task.isPrivate ? ["Private"] : [])).joined(separator: ", ")
        )
        .accessibilityAction(named: "Put Back", restore)
      }
    }
  }

  // Who deleted it, when that wasn't the list's person, and how long is left.
  private var summary: [String] {
    [model.deleter(of: task).map { "Deleted by \($0)" }, model.daysLeft(task)].compactMap(\.self)
  }

  private func restore() { model.restore(task) }
}

// A task's title, with a lock on a private one.
private struct TaskTitle: View {
  let title: String
  let isPrivate: Bool
  let isMuted: Bool

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 6) {
      Text(title)
        .foregroundStyle(isMuted ? .muted : .primary)
      if isPrivate {
        Image(systemName: "lock.fill")
          .font(.footnote)
          .foregroundStyle(.muted)
      }
    }
  }
}
