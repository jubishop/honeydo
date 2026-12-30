import SwiftUI
import Testing
import UIKit

@testable import Honeydo

// SwiftUI resolves colors on its rendering thread while something animates.
@MainActor
struct TextColorTests {
  @Test func resolvesForEachThemeOffTheMainActor() async {
    let danger = UIColor(Color.danger)
    let light = await resolve(danger, in: .light)
    let dark = await resolve(danger, in: .dark)
    #expect(light != dark)
  }

  @concurrent
  private func resolve(_ color: UIColor, in style: UIUserInterfaceStyle) async -> UIColor {
    color.resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
  }
}
