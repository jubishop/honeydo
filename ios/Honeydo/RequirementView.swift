import SwiftUI

// A screen in place of the lists that says what the app needs before it can show them, with a button
// toward it when there is one.
struct RequirementView<Action: View>: View {
  let systemImage: String
  let title: String
  let message: String
  @ViewBuilder let action: Action

  // A scroll view rather than ContentUnavailableView, which clips its text at the largest
  // Dynamic Type sizes, centered while it fits.
  var body: some View {
    NavigationStack {
      GeometryReader { proxy in
        ScrollView {
          content
            .frame(maxWidth: .infinity, minHeight: proxy.size.height)
        }
      }
      .navigationTitle("Honeydo")
    }
  }

  private var content: some View {
    VStack(spacing: 12) {
      Image(systemName: systemImage)
        .font(.largeTitle)
        .foregroundStyle(.tint)
        .accessibilityHidden(true)
      Text(title)
        .font(.title2.bold())
      Text(message)
      action
    }
    .multilineTextAlignment(.center)
    .padding(24)
  }
}
