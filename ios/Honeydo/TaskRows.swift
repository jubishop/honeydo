import HoneydoKit
import SwiftUI
import UniformTypeIdentifiers

// What a drag of a task carries, which nothing outside this app can take.
private struct DraggedTask: Codable, Transferable {
  let id: UUID

  static var transferRepresentation: some TransferRepresentation {
    CodableRepresentation(contentType: .data).visibility(.ownProcess)
  }
}

// A task that a long press picks up to drag. Only a draggable row tells the list it is in that a drag starts
// and ends.
struct DraggableTaskRow: View {
  let task: TaskItem
  let model: ListModel

  var body: some View {
    TaskRow(task: task, model: model).draggable(DraggedTask(id: task.id))
  }
}

extension View {
  // Has nothing else change a list of draggable tasks while the person drags one.
  func followsDragging(in model: ListModel) -> some View {
    onDragSessionUpdated { session in
      switch session.phase {
      case .initial, .active, .ending: model.setDragging(true)
      case .ended, .dataTransferCompleted: model.setDragging(false)
      @unknown default: break
      }
    }
  }
}

// A task: a circle that completes it or puts it back, then its title, when it is due, or until it
// starts, when it does, whether it repeats, who did it and who assigned it, whether it is private, and
// its photo, which opens it, and how many items of its checklist are checked off, which unfolds them. They
// are part of the row, so they move with the task and nothing can be dropped among them. A project has how
// many of its tasks are done instead, and opens them. A template has a dashed circle that does nothing, and
// says what it waits for.
struct TaskRow: View {
  let task: TaskItem
  let model: ListModel
  // Whether it stands for the last time that a repeating task was done, and not for the task to do.
  var showsLastTime = false
  // What a template's next entry waits for, for one of the ways it can come.
  var wait: Wait?
  @State private var deletionQuestion: DeletionQuestion?
  @State private var skipQuestion: SkipQuestion?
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
    // Either loses nothing, and the other undoes it, so a full swipe does it too.
    .swipeActions(edge: .leading) { somedayMove }
    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
      // What is done stays in the history, and the task itself is in another group.
      if !showsLastTime, !isTemplate {
        deletion
        if task.hasNext { skip }
      }
    }
    .deletionAlert($deletionQuestion) { model.delete(task) }
    .skipAlert($skipQuestion, skip: model.skip)
  }

  private var details: some View {
    Button {
      model.open(task)
    } label: {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          TaskTitle(title: task.title, isPrivate: showsPrivate, isMuted: isDone)
          summary.line.font(.footnote).foregroundStyle(.muted)
          if typeSize.isAccessibilitySize { progress }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        if let photo = task.photo { TaskPhotoThumbnail(photo: photo) }
        if !typeSize.isAccessibilitySize { progress }
      }
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("task")
    .accessibilityLabel(task.title)
    .accessibilityValue(spokenSummary)
    .accessibilityHint(task.isProject ? "Opens its tasks." : "Opens it to edit.")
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

  // Every task in a private project is private, so only the project says so.
  private var showsPrivate: Bool { task.isPrivate && task.project == nil }

  // How many of a project's tasks are done, unless the row stands for a turn that is over.
  private var tasksLabel: String? { showsLastTime ? nil : task.tasksLabel }

  @ViewBuilder private var progress: some View {
    if task.isProject {
      HStack(spacing: 4) {
        if let tasksLabel { Text(tasksLabel) }
        Image(systemName: "chevron.right").imageScale(.small)
      }
      .font(.subheadline)
      .foregroundStyle(Color.accentColor)
    }
  }

  // Asks first. A destructive button would take the row away before the answer.
  private var deletion: some View {
    Button("Delete", systemImage: "trash") { deletionQuestion = model.deletion(of: task) }
      .tint(.red)
  }

  // Asks first too, since nothing brings back a turn that was skipped.
  private var skip: some View {
    Button("Skip", systemImage: "forward.end") { skipQuestion = model.skipQuestion(for: task) }
      .tint(.skip)
  }

  @ViewBuilder private var somedayMove: some View {
    if task.isSomeday, !task.isCompleted {
      Button("Move to List", systemImage: "arrow.up") { model.setSomeday(task, false) }
        .tint(.skip)
    } else if task.canWaitForSomeday {
      Button("Move to Someday", systemImage: "archivebox") { model.setSomeday(task, true) }
        .tint(.someday)
    }
  }

  private var isDone: Bool { task.isCompleted || showsLastTime }

  // Whether it is a template itself, rather than a task in a project's.
  private var isTemplate: Bool { task.isTemplate && task.project == nil }

  @ViewBuilder private var circle: some View {
    if task.isTemplate {
      circle(symbol: "circle.dashed").foregroundStyle(.muted).accessibilityHidden(true)
    } else {
      Button {
        model.setCompleted(task, !isDone)
      } label: {
        circle(symbol: isDone ? "checkmark.circle.fill" : "circle")
          .foregroundStyle(isDone ? Color.accentColor : .muted)
          .contentShape(.rect)
      }
      .buttonStyle(.borderless)
      .accessibilityLabel(isDone ? "Put Back \(task.title)" : "Complete \(task.title)")
    }
  }

  private func circle(symbol: String) -> some View {
    Image(systemName: symbol).imageScale(.large).frame(minWidth: 44, minHeight: 44)
  }

  private var summary: TaskSummary {
    TaskSummary(task: task, model: model, showsLastTime: showsLastTime, wait: wait)
  }

  // The same as VoiceOver reads it, with whether it is private and has a photo.
  private var spokenSummary: String {
    let rest = [
      isTemplate ? "Template" : nil, showsPrivate ? "Private" : nil,
      task.photo == nil ? nil : "Has a photo",
      task.isProject ? "Project" : nil, tasksLabel.map { "\($0) done" },
    ]
    return (summary.spoken + rest.compactMap(\.self)).joined(separator: ", ")
  }
}

// What a row says of a task beneath its title.
struct TaskSummary {
  let task: TaskItem
  let model: ListModel
  // Whether it is of the last time that a repeating task was done, and not of the task to do.
  var showsLastTime = false
  // What it waits for, for a template in Upcoming.
  var wait: Wait?

  private var isOverdue: Bool { model.isOverdue(task) }

  // "Done" and the day, for the last time that a repeating task was, or one that other tasks schedule, and who
  // did it when that wasn't the list's person.
  private var lastDone: String? {
    guard showsLastTime || task.isDoneEntry, let day = model.lastDone(task) else { return nil }
    return ["Done \(day)", completer].compactMap(\.self).joined(separator: " ")
  }

  // "Done" and who did it, for a completed task that wasn't done by the list's person.
  private var doneBy: String? {
    task.isCompleted && lastDone == nil ? completer.map { "Done \($0)" } : nil
  }

  private var completer: String? { model.completer(of: task).map { "by \($0)" } }

  // "Starts" and when, until it does, or what a template waits for.
  private var starts: String? {
    guard !task.isTemplate else { return wait?.label ?? task.schedulers.first?.wait.fullLabel }
    guard model.isWaiting(task) else { return nil }
    return model.start(task).map { "Starts \($0)" }
  }

  var isEmpty: Bool { text == nil && !task.showsRepeat }

  // With a symbol for one that comes again, which inside the text would have the audit find that clipped.
  @ViewBuilder var line: some View {
    if !isEmpty {
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        if let text { text }
        if task.showsRepeat { Image(systemName: "repeat") }
      }
    }
  }

  // When it was done, starts, or is due, who did it, and who assigned it, or nil for none.
  private var text: Text? {
    let when = (lastDone ?? starts).map { Text($0) } ?? due
    let people = [doneBy, model.assigner(of: task).map { "From \($0)" }].compactMap(\.self)
      .joined(separator: " \u{00B7} ")
    guard let when, !people.isEmpty else { return when ?? (people.isEmpty ? nil : Text(people)) }
    return Text("\(when) \u{00B7} \(people)")
  }

  // When it is due, and how many turns there are to do when missed ones add up, or nil for neither.
  private var due: Text? {
    guard !task.isTemplate, let text = model.dueAndCount(task) else { return nil }
    return isOverdue ? Text("Overdue: \(text)").foregroundStyle(.danger) : Text(text)
  }

  // The same as VoiceOver reads it.
  var spoken: [String] {
    [
      lastDone ?? starts ?? spokenDue,
      showsLastTime ? nil : task.countLabel,
      task.repeats == nil ? nil : "Repeats",
      task.comesAgain == nil ? nil : "Comes again",
      doneBy,
      model.assigner(of: task).map { "From \($0)" },
    ]
    .compactMap(\.self)
  }

  private var spokenDue: String? {
    guard !task.isTemplate else { return nil }
    return model.due(task).map { "\(isOverdue ? "Overdue:" : "Due") \($0)" }
  }
}

// A deleted task: an arrow that puts it back, then its title, whether it is private, who deleted it, and
// how long it can be put back. Nothing opens it. A swipe offers to permanently delete it.
struct DeletedTaskRow: View {
  let task: DeletedTask
  let model: ListModel
  @State private var question: DeletionQuestion?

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
    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
      Button("Delete", systemImage: "trash") { question = model.erasure(of: task) }.tint(.red)
    }
    .deletionAlert($question) { model.erase(task) }
  }

  // The project it goes back into, whether it was skipped, who did that or deleted it, when that wasn't the
  // list's person, and how long is left.
  private var summary: [String] {
    let deleter = model.deleter(of: task).map { "by \($0)" }
    let what = task.isSkipped ? "Skipped" : deleter.map { _ in "Deleted" }
    return [
      task.project.map { "In \($0)" },
      what.map { [$0, deleter].compactMap(\.self).joined(separator: " ") }, model.daysLeft(task),
    ]
    .compactMap(\.self)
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
