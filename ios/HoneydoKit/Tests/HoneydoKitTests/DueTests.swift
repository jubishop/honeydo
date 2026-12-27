import AppSync
import Foundation
import HoneydoSync
import Testing

@testable import HoneydoKit

struct DueTests {
  @Test(arguments: [
    (-25.0, "Yesterday, 11:00 AM", true), (-1.0, "Today, 11:00 AM", true),
    (0.0, "Today, 12:00 PM", false), (3.0, "Today, 3:00 PM", false),
    (13.0, "Tomorrow, 1:00 AM", false), (144.0, "Thu, Dec 31, 12:00 PM", false),
    (168.0, "Jan 1, 2027, 12:00 PM", false),
  ])
  func aTimeIsOverdueOnceItPasses(hours: Double, text: String, isOverdue: Bool) {
    let due = Due(at: noon + hours * hour)
    let shown = due.text(at: noon, in: losAngeles).replacing("\u{202F}", with: " ")
    #expect(shown == text)
    #expect(due.isOverdue(at: noon, in: losAngeles) == isOverdue)
  }

  @Test(arguments: [
    ("2026-12-23", "Wed, Dec 23", true), ("2026-12-24", "Yesterday", true),
    ("2026-12-25", "Today", false), ("2026-12-26", "Tomorrow", false),
    ("2026-12-27", "Sun, Dec 27", false), ("2027-01-09", "Jan 9, 2027", false),
  ])
  func aDateIsOverdueOnceItPasses(date: String, text: String, isOverdue: Bool) throws {
    let due = try day(date)
    #expect(due.text(at: noon, in: losAngeles) == text)
    #expect(due.isOverdue(at: noon, in: losAngeles) == isOverdue)
    #expect(due.value == .string(date))
  }

  // A time until it comes, and a date until its midnight where the phone is.
  @Test func isAheadUntilItStarts() throws {
    let tokyo = calendar("Asia/Tokyo")
    #expect(Due(at: noon + 0.001).isAhead(of: noon, in: losAngeles))
    #expect(!Due(at: noon).isAhead(of: noon, in: losAngeles))
    #expect(try !day("2026-12-25").isAhead(of: noon, in: losAngeles))
    #expect(try day("2026-12-26").isAhead(of: noon + 12 * hour - 1, in: losAngeles))
    #expect(try !day("2026-12-26").isAhead(of: noon + 12 * hour, in: losAngeles))
    #expect(try !day("2026-12-26").isAhead(of: noon, in: tokyo))
  }

  // It is already December 26 in Tokyo, where a date is the same date and a time the same moment.
  @Test func goesByWhereThePhoneIs() throws {
    let tokyo = calendar("Asia/Tokyo")
    #expect(try day("2026-12-25").isOverdue(at: noon, in: tokyo))
    #expect(try day("2026-12-25").text(at: noon, in: tokyo) == "Yesterday")
    let time = Due(at: noon + hour)
    #expect(!time.isOverdue(at: noon, in: tokyo))
    #expect(time.text(at: noon, in: tokyo).replacing("\u{202F}", with: " ") == "Today, 6:00 AM")
  }

  // Egypt's clocks go from midnight to 1:00 on April 30, 2027, so that day is an hour short.
  @Test func aDayThatStartsLateIsStillADay() throws {
    let cairo = calendar("Africa/Cairo")
    for (today, tomorrow) in [("2027-04-29", "2027-04-30"), ("2027-04-30", "2027-05-01")] {
      let now = try day(today).date(in: cairo) + 12 * hour
      #expect(try day(tomorrow).text(at: now, in: cairo) == "Tomorrow", "\(today)")
      #expect(try day(today).text(at: now + 24 * hour, in: cairo) == "Yesterday", "\(today)")
    }
  }

  @Test func readsWhatATaskHolds() throws {
    #expect(Due(.null) == nil)
    #expect(Due(.integer(milliseconds(noon))) == Due(at: noon))
    #expect(Due(.string("2026-02-03")) == (try day("2026-02-03")))
    #expect(Due(at: noon).value == .integer(milliseconds(noon)))
    #expect(Day(noon, in: losAngeles).text == "2026-12-25")
  }

  @Test func aDateComesAfterThatDaysTimes() throws {
    let late = Due(at: noon + 11 * hour)
    let today = try day("2026-12-25")
    let midnight = Due(at: noon + 12 * hour)
    let ordered = [Due(at: noon), late, today, midnight, try day("2026-12-26")]
    for (place, sooner) in ordered.enumerated() {
      #expect(!sooner.isSooner(than: sooner, in: losAngeles))
      for later in ordered.dropFirst(place + 1) {
        #expect(sooner.isSooner(than: later, in: losAngeles))
        #expect(!later.isSooner(than: sooner, in: losAngeles))
      }
    }
  }
}
