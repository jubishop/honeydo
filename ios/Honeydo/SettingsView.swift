import HoneydoKit
import SwiftUI

// Settings: who uses this phone.
struct SettingsView: View {
  @Bindable var model: SettingsModel
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      Form {
        Section {
          Picker("Who Are You?", selection: $model.selection) {
            ForEach(model.choices) { choice in
              Text(choice.label).tag(choice.person)
            }
          }
          .pickerStyle(.inline)
          .labelsHidden()
          .disabled(model.isChanging)
        } header: {
          Text("Who Are You?")
            .foregroundStyle(.muted)
        } footer: {
          if model.isChanging {
            HStack(spacing: 8) {
              ProgressView()
              Text("Syncing before the change")
                .foregroundStyle(.muted)
            }
          } else {
            Text(
              "Change this if you picked the wrong name. Once everything here has synced, this "
                + "phone shows that person's tasks instead."
            )
            .foregroundStyle(.muted)
          }
        }
      }
      .navigationTitle("Settings")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close", systemImage: "xmark", role: .close) { dismiss() }
            .disabled(model.isChanging)
        }
      }
    }
    // A change that fails says so here.
    .interactiveDismissDisabled(model.isChanging)
    .failureAlert($model.failure)
  }
}
