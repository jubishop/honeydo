import HoneydoKit
import SwiftUI

// The form for a new task, or for one being edited, which also deletes it.
struct TaskFormView: View {
  @Bindable var model: TaskFormModel
  @State private var confirmsDeletion = false
  // The picker that shows beneath its row, if any.
  @State private var openPicker: TimePicker?
  @FocusState private var editsTitle: Bool
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      Form {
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
          TextField("Note", text: $model.draft.note, axis: .vertical)
            .accessibilityLabel("Note")
          if model.canChooseList {
            Picker("List", selection: $model.draft.list) {
              ForEach(model.lists) { choice in
                Text(choice.label).tag(choice.person)
              }
            }
          } else {
            detail("List", model.listLabel)
          }
          if let assigner = model.assigner { detail("From", assigner) }
        }
        TaskPhotoSection(model: model)
        Section {
          Toggle("Due Date", isOn: $model.hasDueDate)
          if model.hasDueDate {
            row(.date, "Date", model.dueDate, .dateTime.month().day().year())
            if openPicker == .date {
              DatePicker("Date", selection: $model.dueDate, displayedComponents: .date)
                .datePickerStyle(.graphical)
            }
            Toggle("Due Time", isOn: $model.hasDueTime)
            if model.hasDueTime {
              row(.time, "Time", model.dueDate, .dateTime.hour().minute())
              if openPicker == .time {
                DatePicker("Time", selection: $model.dueDate, displayedComponents: .hourAndMinute)
                  .datePickerStyle(.wheel)
                  .labelsHidden()
              }
            }
          }
        }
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
            Text("\(model.otherName) can't see a private task.")
              .foregroundStyle(.muted)
          }
        }
        if !model.isNew {
          Section {
            Button(role: .destructive) {
              endEditing()
              confirmsDeletion = true
            } label: {
              Text(deletion).foregroundStyle(.danger)
            }
            .confirmationDialog(deletion, isPresented: $confirmsDeletion) {
              Button(deletion, role: .destructive) { model.delete() }
            } message: {
              Text("This can't be undone.")
            }
          }
        }
      }
      .tint(Color.accentColor)
      .navigationTitle(model.isNew ? "New Task" : "Edit Task")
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

  // When to notify whoever's list the task goes on.
  private var reminders: some View {
    Section {
      Toggle(isOn: $model.draft.notifyWhenDue) {
        Text("When it's due")
        if !model.hasDueTime {
          Text("Add a due time to use this.").foregroundStyle(.muted)
        }
      }
      .disabled(!model.hasDueTime)
      Toggle("At another time", isOn: $model.hasNotifyTime)
      if model.hasNotifyTime {
        row(
          .notifyTime,
          "Time",
          model.notifyTime,
          .dateTime.weekday().month().day().hour().minute()
        )
        if openPicker == .notifyTime {
          DatePicker("Time", selection: $model.notifyTime, in: model.earliestNotifyTime...)
            .datePickerStyle(.wheel)
            .labelsHidden()
        }
      }
      if model.assigns {
        Toggle("Right now", isOn: $model.draft.notifyNow)
      }
    } header: {
      header(model.notifyLabel)
    }
  }

  private func header(_ text: String) -> some View { Text(text).foregroundStyle(.muted) }

  private enum TimePicker {
    case date
    case time
    case notifyTime
  }

  // A row that opens and closes its picker in the form. A compact picker's popover would bring back
  // the keyboard as it closes, which can deadlock the app.
  private func row(
    _ picker: TimePicker,
    _ label: String,
    _ date: Date,
    _ format: Date.FormatStyle
  ) -> some View {
    Button {
      endEditing()
      openPicker = openPicker == picker ? nil : picker
    } label: {
      LabeledContent {
        Text(date, format: format).foregroundStyle(Color.accentColor)
      } label: {
        Text(label).foregroundStyle(Color.primary)
      }
    }
  }

  private var confirmation: String {
    if model.assigns { return "Assign" }
    return model.isNew ? "Add" : "Save"
  }

  private var deletion: String { model.isWithdrawable ? "Withdraw Task" : "Delete Task" }

  private func detail(_ label: String, _ value: String) -> some View {
    LabeledContent(label) { Text(value).foregroundStyle(.muted) }
  }
}
