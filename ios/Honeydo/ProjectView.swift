import HoneydoKit
import SwiftUI

// A project's tasks, or those of a template's, which open over the list that it is on, below a row that opens
// the project's own form.
struct ProjectView: View {
  let id: UUID
  let model: ListModel

  var body: some View {
    if let project = model.project(id) {
      List {
        Section { ProjectDetails(project: project, model: model) }
        Section {
          if project.tasks.isEmpty { Text("No tasks yet").foregroundStyle(.muted) }
          ForEach(project.tasks) { DraggableTaskRow(task: $0, model: model) }
            // As in the list, `reorderable()` can report another place.
            .onMove { model.moveTask(at: $0, to: $1, among: project.tasks) }
        }
      }
      .followsDragging(in: model)
      .navigationTitle(project.title)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button("New Task", systemImage: "plus") { model.add() }
            // One that is done has to be put back first.
            .disabled(project.isCompleted)
        }
      }
    }
  }
}

// When a project starts or is due, whether it repeats, and who assigned it, on a button that opens its form.
private struct ProjectDetails: View {
  let project: TaskItem
  let model: ListModel
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    // As in the list's rows, for a project that becomes overdue and a day that ends.
    TimelineView(.everyMinute) { _ in
      Button {
        model.edit(project)
      } label: {
        let layout =
          typeSize.isAccessibilitySize
          ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout())
        layout {
          Group {
            if summary.isEmpty { Text("No dates") } else { summary.line }
          }
          .foregroundStyle(.muted)
          .frame(maxWidth: .infinity, alignment: .leading)
          HStack(spacing: 4) {
            Text("Edit")
            Image(systemName: "chevron.right").imageScale(.small)
          }
          .foregroundStyle(Color.accentColor)
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(project.isTemplate ? "Edit Template" : "Edit Project")
      .accessibilityValue(spokenSummary)
    }
  }

  private var summary: TaskSummary { TaskSummary(task: project, model: model) }

  private var spokenSummary: String {
    (summary.spoken + (project.isPrivate ? ["Private"] : [])).joined(separator: ", ")
  }
}
