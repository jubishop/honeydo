import Testing

@testable import HoneydoKit

struct PositionTests {
  private static let time = 1_798_228_800_000

  @Test func aKeyOnTopHoldsTheTimeOfTheActionAndSixMoreDigits() {
    for seed in 0..<200 {
      var random = SplitMix64(seed: UInt64(seed))
      let key = Position.onTop(of: "", at: Self.time, using: &random)[0]
      #expect(key.hasPrefix("1798228800000"))
      #expect(key.count == 19)
      #expect(!key.hasSuffix("0"))
    }
  }

  // A phone whose clock is behind still puts its task on top of one it has seen.
  @Test(arguments: [
    ("1798228800000500001", "1798228800001"), ("1798228899999999999", "1798228900000"),
    ("18", "1800000000001"), ("1798228799999999999", "1798228800000"),
  ])
  func aKeyOnTopComesAfterTheTopKeysTime(top: String, start: String) {
    var random = SplitMix64(seed: 1)
    let key = Position.onTop(of: top, at: Self.time, using: &random)[0]
    #expect(key.hasPrefix(start))
    #expect(key > top)
  }

  @Test(arguments: [1, 2, 3, 7, 300, 20_000])
  func keysOnTopTogetherKeepTheirOrder(count: Int) {
    var random = SplitMix64(seed: UInt64(count))
    let keys = Position.onTop(count, of: "1798228800005000001", at: Self.time, using: &random)
    #expect(keys.count == count)
    #expect(zip(keys, keys.dropFirst()).allSatisfy { $0 > $1 })
    #expect(keys.allSatisfy { $0.hasPrefix("1798228800006") && !$0.hasSuffix("0") })
  }

  @Test func aKeyBetweenTwoIsInTheMiddleHalfOfTheirGap() throws {
    var random = SplitMix64(seed: 7)
    for (below, above, range) in [
      ("2", "6", "3"..."5"), ("", "4", "1"..."3"), ("1999999", "2", "199999925"..."199999975"),
      ("17982288", "17982288000001", "1798228800000025"..."1798228800000075"),
    ] {
      for _ in 0..<200 {
        let key = try #require(Position.between(below, above, using: &random))
        #expect(range.contains(key), "\(key) between \(below) and \(above)")
        #expect(!key.hasSuffix("0"))
      }
    }
  }

  // Keys keep coming in between however often tasks go to one place, until none fits.
  @Test(arguments: 0..<50)
  func dragsIntoOneGapStayInOrderUntilAKeyWouldBeTooLong(seed: Int) {
    var random = SplitMix64(seed: UInt64(seed))
    var (below, above) = ("", "1798228800000500001")
    var drags = 0
    while let key = Position.between(below, above, using: &random) {
      #expect(below < key && key < above)
      #expect(key.count <= 100 && !key.hasSuffix("0"))
      if Bool.random(using: &random) { below = key } else { above = key }
      drags += 1
    }
    #expect(drags > 100)
  }

  @Test func equalKeysLeaveNoRoom() {
    var random = SplitMix64(seed: 3)
    #expect(Position.between("15", "15", using: &random) == nil)
    #expect(Position.between("", "", using: &random) == nil)
  }
}
