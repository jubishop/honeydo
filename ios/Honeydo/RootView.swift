import SwiftUI

struct RootView: View {
  let launch: Launch

  var body: some View {
    NavigationStack {
      Group {
        switch launch {
        case .ready:
          ContentUnavailableView("No Tasks", systemImage: "checklist")
        case .failed(let reason):
          ContentUnavailableView(
            "Honeydo Couldn't Open Its Lists",
            systemImage: "exclamationmark.triangle",
            description: Text(reason).foregroundStyle(.muted)
          )
        }
      }
      .navigationTitle("Honeydo")
    }
  }
}
