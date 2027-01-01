import HoneydoKit
import SwiftUI

// One person's list, whose title opens a menu that switches between the two people's: its open tasks,
// which a long press picks up to drag, and collapsed groups of those that are still to start, with the
// templates that wait, those in Someday, which a drag moves too, those that are completed, and those deleted
// lately.
struct ListView: View {
  @State private var model: ListModel
  @State private var upcomingExpanded = false
  @State private var somedayExpanded = false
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
    NavigationStack(path: $model.path) {
      content
        .navigationDestination(for: UUID.self) { ProjectView(id: $0, model: model) }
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
      somedayExpanded = false
      completedExpanded = false
      deletedExpanded = false
    }
    .onChange(of: tapped, initial: true) { _, task in
      guard let task else { return }
      tapped = nil
      model.open(task)
    }
  }

  // The title of the list that shows, which opens a menu of both. The bar's own title menu would make room
  // for a long title by moving the buttons beside it into another menu, and often doesn't tell VoiceOver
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
    // In the default style, a long title isn't cut short, and runs beneath the buttons beside it.
    .menuStyle(.button)
    .buttonStyle(.plain)
  }

  @ViewBuilder private var content: some View {
    if let list = model.list {
      List {
        Section {
          ForEach(list.open) { task in
            DraggableTaskRow(task: task, model: model)
          }
          // `reorderable()` now and then reports the place before the last that a drag passed, when an
          // unfolded checklist makes that one's row tall.
          .onMove { model.moveTask(at: $0, to: $1, among: list.open) }
        }
        if !list.upcomingRows.isEmpty {
          Section {
            DisclosureGroup(
              "Upcoming (\(list.upcomingRows.count))",
              isExpanded: $upcomingExpanded
            ) {
              ForEach(list.upcomingRows) { row in
                switch row {
                case .task(let task): TaskRow(task: task, model: model)
                case .template(let row):
                  TaskRow(task: row.template, model: model, wait: row.wait)
                }
              }
            }
          }
        }
        if !list.someday.isEmpty {
          Section {
            DisclosureGroup("Someday (\(list.someday.count))", isExpanded: $somedayExpanded) {
              ForEach(list.someday) { task in
                DraggableTaskRow(task: task, model: model)
              }
              .onMove { model.moveTask(at: $0, to: $1, among: list.someday) }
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
      .followsDragging(in: model)
      .overlay {
        if list.isEmpty {
          ContentUnavailableView("No Tasks", systemImage: "checklist")
        }
      }
    }
  }
}
