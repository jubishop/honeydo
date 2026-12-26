import HoneydoKit
import SwiftUI

// Settings: who uses this phone, how to turn notifications back on, and Send Feedback.
struct SettingsView: View {
  @Bindable var model: SettingsModel
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL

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
        if model.hasNotificationsOff { notificationsOff }
        Section {
          Button("Send Feedback") { model.openFeedback() }
            .disabled(model.isChanging)
        } footer: {
          Text("Tell us what works, what doesn't, and what you'd like Honeydo to do.")
            .foregroundStyle(.muted)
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
    .keyboardSafeSheet(item: $model.feedback) { FeedbackView(model: $0) }
  }

  private var notificationsOff: some View {
    Section {
      Button("Turn On in iPhone Settings") {
        guard let url = URL(string: UIApplication.openNotificationSettingsURLString) else { return }
        openURL(url)
      }
    } header: {
      Text("Notifications Are Off")
        .foregroundStyle(.muted)
    } footer: {
      Text(
        "This phone can't remind you of your tasks, or tell you when one is assigned to you or "
          + "one you assigned is done."
      )
      .foregroundStyle(.muted)
    }
  }
}
