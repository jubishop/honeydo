import HoneydoKit
import SwiftUI

// The form's row that says which task checking this one off schedules, and opens the list to pick from.
struct ScheduleRow: View {
  let model: TaskFormModel

  var body: some View {
    NavigationLink(value: ScheduleView.Destination()) {
      LabeledContent("Schedule") { Text(model.pickLabel).foregroundStyle(Color.accentColor) }
    }
  }
}

// The tasks on both lists that checking the form's task off can schedule, with a search.
struct ScheduleView: View {
  struct Destination: Hashable {}

  let model: TaskFormModel
  @State private var search = ""
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    let sections = model.pickSections(matching: search)
    List {
      if !model.isTemplate, search.isEmpty {
        Section { choice("This task", isPicked: model.picked == nil) { model.pick(nil) } }
      }
      ForEach(sections) { section in
        Section {
          ForEach(section.choices) { task in
            choice(task.title, task.detail, isPicked: model.picked == task.id) {
              model.pick(task.id)
            }
          }
        } header: {
          Text(section.label).foregroundStyle(.muted)
        }
      }
    }
    .overlay { if sections.isEmpty { nothing } }
    .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always))
    .navigationTitle("Schedule")
    .navigationBarTitleDisplayMode(.inline)
  }

  @ViewBuilder private var nothing: some View {
    if !search.isEmpty {
      ContentUnavailableView.search(text: search)
    } else {
      ContentUnavailableView("No Other Tasks", systemImage: "checklist")
    }
  }

  private func choice(
    _ title: String,
    _ detail: String = "",
    isPicked: Bool,
    pick: @escaping () -> Void
  ) -> some View {
    Button {
      pick()
      endEditing()
      dismiss()
    } label: {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          Text(title).foregroundStyle(Color.primary)
          if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(.muted) }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        if isPicked { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
      }
      .contentShape(.rect)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(title)
    .accessibilityValue(detail)
    .accessibilityAddTraits(isPicked ? [.isButton, .isSelected] : .isButton)
  }
}

// For an entry, when another one comes, and for a template, each task and template that schedules it. A tap
// opens the template, or what schedules this one, in place of the form.
struct LinkedTasksSection: View {
  let model: TaskFormModel

  var body: some View {
    if let again = model.comesAgain {
      Section { row("Comes Again", again.wait.label, isTemplate: true, opens: again.template) }
    }
    if !model.schedulers.isEmpty {
      Section {
        ForEach(model.schedulers) { scheduler in
          row(scheduler.wait.fullLabel, isTemplate: scheduler.isTemplate, opens: scheduler.id)
        }
      }
    }
  }

  private func row(
    _ title: String,
    _ detail: String? = nil,
    isTemplate: Bool,
    opens id: UUID
  ) -> some View {
    LinkedTaskRow(title: title, detail: detail, kind: isTemplate ? "Template" : "Task") {
      endEditing()
      model.open(id)
    }
  }
}

private struct LinkedTaskRow: View {
  let title: String
  let detail: String?
  let kind: String
  let open: () -> Void
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    Button(action: open) {
      let layout =
        typeSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
        : AnyLayout(HStackLayout(spacing: 12))
      layout {
        VStack(alignment: .leading, spacing: 2) {
          Text(title).foregroundStyle(Color.primary)
          if let detail { Text(detail).font(.footnote).foregroundStyle(.muted) }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        HStack(spacing: 4) {
          Text(kind)
          Image(systemName: "chevron.right").imageScale(.small)
        }
        .foregroundStyle(Color.accentColor)
      }
      .contentShape(.rect)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(title)
    .accessibilityValue(detail ?? "")
    .accessibilityHint("Opens the \(kind.lowercased()).")
    .accessibilityAddTraits(.isButton)
  }
}

// A template's dates, which count from the day that its wait ends.
struct TemplateDatesSection: View {
  @Bindable var model: TaskFormModel
  @Binding var openPicker: FormPicker?

  var body: some View {
    Section {
      Toggle(isOn: $model.hasStartDate) {
        Text("Start Date")
        if model.hasStartDate { thatDay }
      }
      if model.hasStartDate {
        Toggle("Start Time", isOn: $model.hasStartTime)
        if model.hasStartTime {
          TimeRow(
            picker: .startTime,
            time: $model.startDate,
            times: model.startDates,
            openPicker: $openPicker
          )
        }
      }
      Toggle(isOn: $model.hasDueDate) {
        Text("Due Date")
        if model.hasDueDate, !model.hasStartDate { thatDay }
      }
      if model.hasDueDate {
        if model.hasStartDate {
          DaysRow(
            picker: .dueDate,
            days: $model.dueDays,
            choices: model.dueDayChoices,
            model: model,
            openPicker: $openPicker
          )
        }
        Toggle("Due Time", isOn: $model.hasDueTime)
        if model.hasDueTime {
          TimeRow(
            picker: .dueTime,
            time: $model.dueDate,
            times: model.dueDates,
            openPicker: $openPicker
          )
        }
      }
    } footer: {
      Text("That day is when the wait ends.").foregroundStyle(.muted)
    }
  }

  private var thatDay: some View { Text("That day").foregroundStyle(.muted) }
}

// The row for the day of a template's date, by how far it is from the day that the wait ends, with a wheel
// while that is open.
struct DaysRow: View {
  let picker: FormPicker
  @Binding var days: Int
  let choices: ClosedRange<Int>
  let model: TaskFormModel
  @Binding var openPicker: FormPicker?

  var body: some View {
    PickerRow(
      picker: picker,
      label: "Date",
      value: Text(model.label(ofDays: days)),
      openPicker: $openPicker
    )
    if openPicker == picker {
      Picker("Date", selection: $days) {
        ForEach(choices, id: \.self) { Text(model.label(ofDays: $0)).tag($0) }
      }
      .pickerStyle(.wheel)
      .labelsHidden()
    }
  }
}

extension View {
  // Has a `ScheduleRow` in this stack open the list to pick from.
  func scheduleDestination(_ model: TaskFormModel) -> some View {
    navigationDestination(for: ScheduleView.Destination.self) { _ in ScheduleView(model: model) }
  }

  // Asks before opening another task in place of a form with changes.
  func leavingAlert(
    _ leaving: Binding<TaskFormModel.Leaving?>,
    leave: @escaping (TaskFormModel.Leaving) -> Void
  ) -> some View {
    keyboardSafeAlert(item: leaving) { leaving in
      leaving.title
    } actions: { leaving in
      Button("Close", role: .destructive) { leave(leaving) }
      Button("Cancel", role: .cancel) {}
    } message: { leaving in
      Text(leaving.message)
    }
  }
}
