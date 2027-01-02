import AppSyncPhone
import HoneydoKit
import SwiftUI

struct RootView: View {
  let launch: AppLaunch
  @Environment(\.scenePhase) private var scenePhase

  var body: some View {
    Group {
      switch launch.state {
      case .locked: Color.clear
      case .ready(let app): PhaseView(app: app)
      case .failed(let reason): FailureView(reason: reason)
      }
    }
    .onChange(of: scenePhase, initial: true) { _, phase in
      if phase == .active { launch.open(inFront: true) }
    }
  }
}

// First launch's wait for the names and choice of who uses the phone, then the lists, which sync
// while the app is active, until the server requires an update.
private struct PhaseView: View {
  let app: AppModel
  @Environment(\.scenePhase) private var scenePhase

  var body: some View {
    Group {
      switch app.phase {
      case .loading: Color.clear
      case .naming(let problem): NamingView(problem: problem)
      case .choosing(let names): WelcomeView(app: app, names: names)
      case .chosen(let viewer): HomeView(app: app, viewer: viewer)
      case .updateRequired: RequiredUpdateView()
      case .failed(let reason): FailureView(reason: reason)
      }
    }
    .environment(app.photos)
    .onChange(of: scenePhase, initial: true) { _, phase in
      switch phase {
      case .active: app.setActive(true)
      case .background: app.enterBackground()
      default: app.setActive(false)
      }
    }
    .onTimeChange { app.notifications.timeChanged() }
  }
}

// The lists, with what sync can't keep up with below them, and Settings, which stays open as the
// phone changes hands and the lists become the other person's.
private struct HomeView: View {
  @Bindable var app: AppModel
  let viewer: Viewer

  // The notice is below the lists' navigation stack, not an inset of it, which would leave no room on the
  // stack's screens and cover the end of each.
  var body: some View {
    VStack(spacing: 0) {
      ListView(
        model: ListModel(household: app.household, viewer: viewer),
        tapped: $app.tapped
      ) {
        app.openSettings(for: viewer)
      }
      .id(viewer)
      if let notice = app.sync.notice {
        // Gets the height its text needs, which can be over half the screen at the largest size.
        SyncNoticeBar(notice: notice)
          .layoutPriority(1)
      }
    }
    .keyboardSafeSheet(item: $app.settings) { SettingsView(model: $0) }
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
  let names: PersonNames

  var body: some View {
    NavigationStack {
      Form {
        Section {
          ForEach(names.choices) { choice in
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
