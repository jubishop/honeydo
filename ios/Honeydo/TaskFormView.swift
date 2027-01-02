import HoneydoKit
import SwiftUI

// The form for a new task or project, or for one being edited, which also skips or deletes it.
struct TaskFormView: View {
  @Bindable var model: TaskFormModel
  @State private var deletionQuestion: DeletionQuestion?
  @State private var skipQuestion: SkipQuestion?
  // The picker that shows beneath its row, if any.
  @State private var openPicker: FormPicker?
  // The history, or the list to pick from, while it covers the form.
  @State private var path = NavigationPath()
  @FocusState private var editsTitle: Bool
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    ScrollViewReader { form($0) }
  }

  private func form(_ scroll: ScrollViewProxy) -> some View {
    // Editing ends before either opens, so nothing brings the keyboard back as it closes.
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
          FormFooter(
            notes: [
              model.becomesVisible
                ? "\(model.otherName) can see this project, so they will see this task too." : nil,
              showsPrivate ? nil : model.linkedPrivacy,
            ],
            // In a project, nothing else says so.
            warning: model.isInProject ? model.scheduleWarning : nil
          )
        }
        LinkedTasksSection(model: model)
        if !model.draft.isProject { ChecklistSection(model: model) { scroll.scrollTo($0) } }
        TaskPhotoSection(model: model)
        if model.isTemplate {
          TemplateDatesSection(model: model, openPicker: $openPicker)
        } else if !model.isInProject {
          dates
        }
        if !model.isUndated { RepeatSection(model: model, openPicker: $openPicker) }
        reminders
        if model.assigns {
          Section {
            Toggle("When it's done", isOn: $model.draft.notifyWhenDone)
          } header: {
            header("Notify Me")
          }
        }
        if showsPrivate {
          Section {
            Toggle("Private", isOn: $model.draft.isPrivate).disabled(!model.canBePrivate)
          } footer: {
            FormFooter(
              notes: [
                "\(model.otherName) can't see a private \(kind.lowercased()).", model.linkedPrivacy,
              ]
            )
          }
        }
        if model.canDelete {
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
      .scheduleDestination(model)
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
      .leavingAlert($model.leaving, leave: model.leave)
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

  // One that picks link to another that can't be hidden shows the switch off, and says why.
  private var showsPrivate: Bool { model.canBePrivate || model.isKeptVisible }

  // When it starts and is due, or that it waits in Someday, which has neither.
  private var dates: some View {
    Section {
      // Its choices are short enough to show whole at every text size, so it needs no `ChoicePicker`.
      Picker("Starts", selection: $model.starts) {
        ForEach(TaskFormModel.Starts.allCases, id: \.self) { Text($0.label).tag($0) }
      }
      if !model.isSomeday { startAndDue }
    } footer: {
      if model.isSomeday {
        FormFooter(
          notes: ["Waits under Someday, with no dates, repeat, or timed reminders."],
          // The section that says so otherwise doesn't show.
          warning: model.scheduleWarning
        )
      }
    }
  }

  @ViewBuilder private var startAndDue: some View {
    if model.hasStartDate {
      DateRow(
        picker: .startDate,
        date: $model.startDate,
        dates: model.startDates,
        openPicker: $openPicker
      )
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
    Toggle("Due Date", isOn: $model.hasDueDate)
    if model.hasDueDate {
      DateRow(
        picker: .dueDate,
        date: $model.dueDate,
        dates: model.dueDates,
        openPicker: $openPicker
      )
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
  }

  // When to notify whoever's list the task goes on. In a project or Someday, that is only at once.
  @ViewBuilder private var reminders: some View {
    if !model.isUndated || model.canNotifyNow {
      Section {
        if !model.isUndated { timedReminders }
        if model.canNotifyNow { Toggle("Right now", isOn: $model.draft.notifyNow) }
      } header: {
        header(model.notifyLabel)
      } footer: {
        FormFooter(notes: [model.reminderSummary])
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
    Toggle("Until it's done", isOn: $model.remindsUntilDone)
    if model.hasFirstTime { firstTime }
    if model.remindsUntilDone {
      IntervalRow(
        picker: .remindInterval,
        label: "Remind every",
        every: $model.remindEvery,
        unit: $model.remindUnit,
        openPicker: $openPicker
      )
    }
  }

  // When the reminders begin that no date does.
  @ViewBuilder private var firstTime: some View {
    if model.isTemplate {
      DaysRow(
        picker: .notifyDay,
        label: "First",
        days: $model.notifyDays,
        choices: model.notifyDayChoices,
        model: model,
        openPicker: $openPicker
      )
      TimeRow(
        picker: .notifyTime,
        time: $model.notifyTime,
        times: .distantPast ... .distantFuture,
        openPicker: $openPicker
      )
    } else {
      PickerRow(
        picker: .notifyTime,
        label: "First",
        value: Text(model.notifyTimeLabel),
        openPicker: $openPicker
      )
      if openPicker == .notifyTime {
        DatePicker("First", selection: $model.notifyTime, in: model.earliestNotifyTime...)
          .datePickerStyle(.wheel)
          .labelsHidden()
      }
    }
  }

  private func header(_ text: String) -> some View { Text(text).foregroundStyle(.muted) }

  private var confirmation: String {
    if model.assigns { return "Assign" }
    return model.isNew ? "Add" : "Save"
  }

  private func detail(_ label: String, _ value: String) -> some View {
    LabeledContent(label) { Text(value).foregroundStyle(.muted) }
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
