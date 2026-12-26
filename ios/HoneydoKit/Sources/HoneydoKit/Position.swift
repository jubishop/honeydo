import AppSync
import HoneydoSync

// Where a task goes in its list: decimal digits that never end in 0, whose greatest comes first,
// compared as text, which orders them as decimal fractions.
enum Position {
  // The digits of a time in milliseconds, which a key made to go on top begins with.
  private static let timeDigits = 13

  // Keys for this many tasks that go on top together, the first of them first. They begin with the
  // action's time, so actions on two phones settle as if they had happened in turn, or with a
  // millisecond after the top key's when that is later. Six random digits follow. A task that is still
  // to start takes that time instead, and so goes on top once it starts.
  static func onTop(
    _ count: Int = 1,
    of top: String,
    at time: Int,
    using random: inout some RandomNumberGenerator
  ) -> [String] {
    let digits = digits(top)
    let topTime = (0..<timeDigits).reduce(0) { $0 * 10 + (digits.indices ~= $1 ? digits[$1] : 0) }
    let start = max(time, topTime + 1).padded(to: timeDigits)
    // Each task has a share of what six digits can hold, for keys that stay in order.
    let share = 1_000_000 / count
    return (1...count)
      .map { place in
        var rest = 1_000_000 - place * share + Int.random(in: 0..<share - 1, using: &random)
        if rest.isMultiple(of: 10) { rest += 1 }
        return start + rest.padded(to: 6)
      }
  }

  // A random key from the middle half of the gap between two, with enough digits to leave a million
  // choices there, so tasks that two phones put in one gap hardly ever get the same key. `below` is
  // empty at the end of the list. It returns nil when the two leave no gap, or none that a key of the
  // most digits fits in.
  static func between(
    _ below: String,
    _ above: String,
    using random: inout some RandomNumberGenerator
  ) -> String? {
    let (below, above) = (digits(below), digits(above))
    var key: [Int] = []
    // The gap, counted in units of the key's last digit.
    var gap = 0
    while gap < 2_500_000 {
      guard key.count < SyncLimits.position else { return nil }
      let index = key.count
      let digit = below.indices ~= index ? below[index] : 0
      gap = gap * 10 + (above.indices ~= index ? above[index] : 0) - digit
      key.append(digit)
    }
    var carry = gap / 4 + Int.random(in: 0..<gap / 2, using: &random)
    if (carry + key[key.count - 1]).isMultiple(of: 10) { carry += 1 }
    for index in key.indices.reversed() {
      carry += key[index]
      key[index] = carry % 10
      carry /= 10
    }
    return key.map(String.init).joined()
  }

  private static func digits(_ key: String) -> [Int] {
    key.utf8.map { Int($0) - Int(UInt8(ascii: "0")) }
  }
}
