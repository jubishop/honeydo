import SwiftUI

// Text colors that keep a 4.5:1 contrast at small sizes in light and dark mode, which the system's
// secondary label and red fall just short of.
extension ShapeStyle where Self == Color {
  // De-emphasized text, such as why something failed.
  static var muted: Color { Color(uiColor: .label).opacity(0.7) }

  // Overdue tasks, and Delete Task.
  static var danger: Color {
    Color(
      light: UIColor(red: 0.72, green: 0.09, blue: 0.09, alpha: 1),
      dark: UIColor(red: 1, green: 0.63, blue: 0.6, alpha: 1)
    )
  }

  // Behind the white symbol of a swiped row's Skip and Move to List. It is the accent color's shade for light
  // mode, since the one for dark mode is too light for white.
  static var skip: Color { Color(red: 0.56, green: 0.33, blue: 0) }

  // Behind that of its Move to Someday.
  static var someday: Color { Color(red: 0.34, green: 0.33, blue: 0.79) }
}

extension Color {
  // A color for each theme. SwiftUI can ask for it on its rendering thread while something animates, where a closure
  // on the main actor, as they are here by default, crashes the app.
  init(light: UIColor, dark: UIColor) {
    self.init(
      uiColor: UIColor { @Sendable traits in
        traits.userInterfaceStyle == .dark ? dark : light
      }
    )
  }
}
