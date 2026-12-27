import Foundation

// A way to move a task in its list, or an item in its checklist, without dragging it, as VoiceOver
// offers.
public enum Move: CaseIterable, Sendable {
  case up
  case down
  case toTop
  case toBottom

  public var label: String {
    switch self {
    case .up: "Move Up"
    case .down: "Move Down"
    case .toTop: "Move to Top"
    case .toBottom: "Move to Bottom"
    }
  }

  // The ways that one of these can move from where it is.
  static func all(of id: UUID, in order: [UUID]) -> [Move] {
    guard let index = order.firstIndex(of: id) else { return [] }
    return allCases.filter { move in
      switch move {
      case .up, .toTop: index > 0
      case .down, .toBottom: index < order.count - 1
      }
    }
  }

  // Which of the others this moves one of these to just before, or nil for the end.
  func next(for id: UUID, in order: [UUID]) -> UUID? {
    guard let index = order.firstIndex(of: id) else { return nil }
    switch self {
    case .up: return order[..<index].last
    case .down: return order.dropFirst(index + 2).first
    case .toTop: return order.first
    case .toBottom: return nil
    }
  }

  // Which of these a drag moved, and which it goes just before, or nil for the end, from the offsets
  // that SwiftUI's `onMove` reports.
  static func drag(
    from offsets: IndexSet,
    to place: Int,
    in order: [UUID]
  ) -> (id: UUID, next: UUID?)? {
    guard let index = offsets.first, order.indices.contains(index) else { return nil }
    return (order[index], order.indices.contains(place) ? order[place] : nil)
  }
}
