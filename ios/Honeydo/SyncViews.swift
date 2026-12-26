import AppSyncPhone
import HoneydoKit
import SwiftUI

// A bar below the lists while the phone is offline or the server can't be reached, with how many
// edits wait to sync.
struct SyncNoticeBar: View {
  let notice: SyncNotice

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      Image(systemName: notice.systemImage)
        .foregroundStyle(.muted)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(notice.title)
          .font(.subheadline.weight(.semibold))
        Text(notice.detail)
          .font(.footnote)
          .foregroundStyle(.muted)
      }
      Spacer(minLength: 0)
    }
    .padding(.horizontal)
    .padding(.vertical, 10)
    .frame(maxWidth: .infinity)
    .background(.bar)
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("Sync Notice")
  }
}

// First launch, until the server tells the two people's names, which needs a connection.
struct NamingView: View {
  let problem: AppModel.NamingProblem?

  var body: some View {
    switch problem {
    case nil:
      ProgressView()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    case .offline:
      RequirementView(
        systemImage: "wifi.slash",
        title: "You're Offline",
        message: "Honeydo needs a connection the first time you open it, to get your household's "
          + "names. It goes on by itself once you're online."
      ) {}
    case .unreachable:
      RequirementView(
        systemImage: "exclamationmark.icloud",
        title: "Can't Reach the Server",
        message: "Honeydo gets your household's names from its server the first time you open it. "
          + "It keeps trying."
      ) {}
    }
  }
}

// Shown once the server no longer serves this build. The phone keeps its tasks and its waiting edits
// for the updated build to sync.
struct RequiredUpdateView: View {
  // Honeydo ships only through TestFlight.
  private static let testFlight: URL = {
    guard let url = URL(string: "https://testflight.apple.com") else {
      preconditionFailure("The TestFlight URL is invalid")
    }
    return url
  }()

  @Environment(\.openURL) private var openURL

  var body: some View {
    RequirementView(
      systemImage: "arrow.down.app",
      title: "Update Honeydo",
      message: "This version of Honeydo can no longer sync. Install the latest version from "
        + "TestFlight. Your edits stay on this phone until then."
    ) {
      // A bordered button's tinted fill falls short of the contrast audit, so the text alone takes a
      // full-height tap target.
      Button {
        openURL(Self.testFlight)
      } label: {
        Text("Open TestFlight")
          .frame(minHeight: 44)
      }
      .padding(.top, 8)
    }
  }
}
