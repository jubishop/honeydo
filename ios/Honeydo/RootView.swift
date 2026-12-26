import HoneydoKit
import SwiftUI

struct RootView: View {
  let launch: Launch

  var body: some View {
    switch launch {
    case .ready(let app): PhaseView(app: app)
    case .failed(let reason): FailureView(reason: reason)
    }
  }
}

// First launch's choice of who uses the phone, then the lists.
private struct PhaseView: View {
  let app: AppModel

  var body: some View {
    switch app.phase {
    case .loading: Color.clear
    case .choosing: WelcomeView(app: app)
    case .chosen(let person):
      ListView(model: ListModel(household: app.household, viewer: person))
        .id(person)
    case .failed(let reason): FailureView(reason: reason)
    }
  }
}

private struct FailureView: View {
  let reason: String

  var body: some View {
    NavigationStack {
      ContentUnavailableView(
        "Honeydo Couldn't Open Its Lists",
        systemImage: "exclamationmark.triangle",
        description: Text(reason).foregroundStyle(.muted)
      )
      .navigationTitle("Honeydo")
    }
  }
}

// First launch: someone says which of the household's two people they are, which opens the lists.
private struct WelcomeView: View {
  @Bindable var app: AppModel

  var body: some View {
    NavigationStack {
      Form {
        Section {
          ForEach(app.choices) { choice in
            Button(choice.label) { app.choose(choice) }
          }
        } header: {
          Text("Who Are You?")
            .foregroundStyle(.muted)
        } footer: {
          Text("Pick your own name on every phone you use, and your tasks come with you.")
            .foregroundStyle(.muted)
        }
      }
      .navigationTitle("Welcome to Honeydo")
      .failureAlert($app.failure)
    }
  }
}
