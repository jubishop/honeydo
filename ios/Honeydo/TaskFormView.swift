import HoneydoKit
import SwiftUI

// The form for a new task or project, or for one being edited, which also skips or deletes it.
struct TaskFormView: View {
  @Bindable var model: TaskFormModel
  @State private var deletionQuestion: DeletionQuestion?
  @State private var skipQuestion: SkipQuestion?
  // The picker that shows beneath its row, if any.
  @State private var openPicker: FormPicker?
  // The history, while it covers the form.
  @State private var path = NavigationPath()
  @FocusState private var editsTitle: Bool
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    ScrollViewReader { form($0) }
  }

  private func form(_ scroll: ScrollViewProxy) -> some View {
    // Editing ends before the history opens, so nothing brings the keyboard back as it closes.
    NavigationStack(
      path: Binding(
        get: { path },
        set: { path in
          endEditing()
          self.path = path
        }
      )
    ) {
      Form {
        if model.canChooseKind {
          Section {
            Picker("Kind", selection: $model.draft.isProject) {
              Text("Task").tag(false)
              Text("Project").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
          }
        }
        Section {
          // A field that wraps loses its name once it holds text, unless it has a label too.
          TextField("Title", text: $model.draft.title, axis: .vertical)
            .accessibilityLabel("Title")
            .submitLabel(.done)
            .focused($editsTitle)
            .onChange(of: model.draft.title) { _, title in
              // A long title wraps, but Return ends it, and what is pasted becomes one line.
              guard title.contains(where: \.isNewline) else { return }
              model.draft.title = title.split(whereSeparator: \.isNewline).joined(separator: " ")
              editsTitle = false
            }
            // The list's choices are rows while the text is large. Once it isn't, this row would keep
            // their height, unless it's a new one.
            .id(typeSize.isAccessibilitySize)
          NoteField(model: model)
          if model.canChooseList {
            ChoicePicker(label: "List", selection: $model.place) { places }
          } else {
            detail("List", model.placeLabel)
          }
          if let assigner = model.assigner { detail("From", assigner) }
          HistoryRow(model: model)
        } footer: {
          if model.becomesVisible {
            Text("\(model.otherName) can see this project, so they will see this task too.")
              .foregroundStyle(.muted)
          }
        }
        if !model.draft.isProject { ChecklistSection(model: model) { scroll.scrollTo($0) } }
        TaskPhotoSection(model: model)
        if !model.isInProject { dates }
        reminders
        if model.assigns {
          Section {
            Toggle("When it's done", isOn: $model.draft.notifyWhenDone)
          } header: {
            header("Notify Me")
          }
        }
        if model.canBePrivate {
          Section {
            Toggle("Private", isOn: $model.draft.isPrivate)
          } footer: {
            Text("\(model.otherName) can't see a private \(kind.lowercased()).")
              .foregroundStyle(.muted)
          }
        }
        if !model.isNew {
          Section {
            if model.canSkip {
              Button("Skip") { skipQuestion = model.skipQuestion }
                .skipAlert($skipQuestion, skip: model.skip)
            }
            Button(role: .destructive) {
              deletionQuestion = model.deletion
            } label: {
              Text("Delete \(kind)").foregroundStyle(.danger)
            }
            .deletionAlert($deletionQuestion, delete: model.delete)
          }
        }
      }
      .tint(Color.accentColor)
      .historyDestination()
      .navigationTitle(model.title)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel", systemImage: "xmark", role: .cancel) {
            endEditing()
            dismiss()
          }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(confirmation, systemImage: "checkmark", role: .confirm) {
            endEditing()
            model.save()
          }
          .disabled(!model.canSave)
        }
      }
      .photoSources(model)
      .failureAlert($model.failure)
      .task { if model.isNew { editsTitle = true } }
    }
    .interactiveDismissDisabled(model.hasChanges)
  }

  // Both lists, each with its projects beneath, which have a symbol to tell them from a list.
  private var places: some View {
    ForEach(model.lists) { list in
      Section {
        Text(list.label).tag(TaskFormModel.Place.list(list.id))
        ForEach(list.projects) { project in
          Label(project.title, systemImage: "folder").tag(TaskFormModel.Place.project(project.id))
        }
      }
    }
  }

  private var kind: String { model.draft.isProject ? "Project" : "Task" }

  // When it starts and is due, and how it repeats.
  @ViewBuilder private var dates: some View {
    Section {
      Toggle("Start Date", isOn: $model.hasStartDate)
      if model.hasStartDate {
        datePicker(.startDate, $model.startDate, in: model.startDates)
        Toggle("Start Time", isOn: $model.hasStartTime)
        if model.hasStartTime {
          timePicker(.startTime, $model.startDate, in: model.startDates)
        }
      }
      Toggle("Due Date", isOn: $model.hasDueDate)
      if model.hasDueDate {
        datePicker(.dueDate, $model.dueDate, in: model.dueDates)
        Toggle("Due Time", isOn: $model.hasDueTime)
        if model.hasDueTime { timePicker(.dueTime, $model.dueDate, in: model.dueDates) }
      }
    }
    RepeatSection(model: model, openPicker: $openPicker)
  }

  // When to notify whoever's list the task goes on. In a project, that is only at once.
  @ViewBuilder private var reminders: some View {
    if !model.isInProject || model.assigns {
      Section {
        if !model.isInProject { timedReminders }
        if model.assigns {
          Toggle("Right now", isOn: $model.draft.notifyNow)
        }
      } header: {
        header(model.notifyLabel)
      }
    }
  }

  @ViewBuilder private var timedReminders: some View {
    Toggle(isOn: $model.draft.notifyWhenStarts) {
      Text("When it starts")
      if !model.hasStartTime {
        Text("Add a start time to use this.").foregroundStyle(.muted)
      }
    }
    .disabled(!model.hasStartTime)
    Toggle(isOn: $model.draft.notifyWhenDue) {
      Text("When it's due")
      if !model.hasDueTime {
        Text("Add a due time to use this.").foregroundStyle(.muted)
      }
    }
    .disabled(!model.hasDueTime)
    Toggle("At another time", isOn: $model.hasNotifyTime)
    if model.hasNotifyTime {
      PickerRow(
        picker: .notifyTime,
        label: "Time",
        value: Text(
          model.notifyTime,
          format: .dateTime.weekday().month().day().hour().minute()
        ),
        openPicker: $openPicker
      )
      if openPicker == .notifyTime {
        DatePicker("Time", selection: $model.notifyTime, in: model.earliestNotifyTime...)
          .datePickerStyle(.wheel)
          .labelsHidden()
      }
    }
  }

  private func header(_ text: String) -> some View { Text(text).foregroundStyle(.muted) }

  // The rows for the day of a start or due date, and for its time, each with its picker while that is
  // open.
  @ViewBuilder
  private func datePicker(
    _ picker: FormPicker,
    _ date: Binding<Date>,
    in dates: ClosedRange<Date>
  ) -> some View {
    PickerRow(
      picker: picker,
      label: "Date",
      value: Text(date.wrappedValue, format: .dateTime.month().day().year()),
      openPicker: $openPicker
    )
    if openPicker == picker {
      DatePicker("Date", selection: date, in: dates, displayedComponents: .date)
        .datePickerStyle(.graphical)
    }
  }

  @ViewBuilder
  private func timePicker(
    _ picker: FormPicker,
    _ date: Binding<Date>,
    in dates: ClosedRange<Date>
  ) -> some View {
    PickerRow(
      picker: picker,
      label: "Time",
      value: Text(date.wrappedValue, format: .dateTime.hour().minute()),
      openPicker: $openPicker
    )
    if openPicker == picker {
      DatePicker("Time", selection: date, in: dates, displayedComponents: .hourAndMinute)
        .datePickerStyle(.wheel)
        .labelsHidden()
    }
  }

  private var confirmation: String {
    if model.assigns { return "Assign" }
    return model.isNew ? "Add" : "Save"
  }

  private func detail(_ label: String, _ value: String) -> some View {
    LabeledContent(label) { Text(value).foregroundStyle(.muted) }
  }
}

// The pickers that open beneath their rows, one at a time.
enum FormPicker {
  case startDate
  case startTime
  case dueDate
  case dueTime
  case repeatInterval
  case yearDate
  case notifyTime
}

// A menu of choices or, once the text is large, a row of the form for each beneath the label, since a
// menu's button keeps to one line and would cut a long choice short.
struct ChoicePicker<Choice: Hashable, Choices: View>: View {
  let label: String
  @Binding var selection: Choice
  @ViewBuilder let choices: Choices
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    if typeSize.isAccessibilitySize {
      Picker(selection: $selection) {
        choices
      } label: {
        // In the choices' own color, it would look like one of them.
        Text(label).foregroundStyle(.muted)
      }
      .pickerStyle(.inline)
    } else {
      Picker(label, selection: $selection) { choices }
    }
  }
}

// A row that opens and closes its picker in the form. A compact picker's popover would bring back the
// keyboard as it closes, which can deadlock the app.
struct PickerRow: View {
  let picker: FormPicker
  let label: String
  let value: Text
  @Binding var openPicker: FormPicker?

  var body: some View {
    Button {
      endEditing()
      openPicker = openPicker == picker ? nil : picker
    } label: {
      LabeledContent {
        value.foregroundStyle(Color.accentColor)
      } label: {
        Text(label).foregroundStyle(Color.primary)
      }
    }
  }
}

extension View {
  // Asks before going on to a task's next turn without doing this one.
  func skipAlert(
    _ question: Binding<SkipQuestion?>,
    skip: @escaping (SkipQuestion) -> Void
  ) -> some View {
    keyboardSafeAlert(item: question) { question in
      question.title
    } actions: { question in
      Button("Skip") { skip(question) }
      Button("Cancel", role: .cancel) {}
    } message: { question in
      Text(question.message)
    }
  }

  // Asks before deleting a task.
  func deletionAlert(
    _ question: Binding<DeletionQuestion?>,
    delete: @escaping () -> Void
  ) -> some View {
    keyboardSafeAlert(item: question) { question in
      question.title
    } actions: { question in
      Button(question.button, role: .destructive, action: delete)
      Button("Cancel", role: .cancel) {}
    } message: { question in
      Text(question.message)
    }
  }
}
