import SwiftUI

extension View {
  // Runs `action` when the day ends, the clock is set, or the phone's time zone changes.
  func onTimeChange(_ action: @escaping () -> Void) -> some View {
    onReceive(
      NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)
    ) { _ in action() }
    .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
      action()
    }
  }
}
