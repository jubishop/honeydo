import Foundation

// A web or email address in a note, which a tap opens.
public struct NoteLink: Equatable, Sendable {
  // As the note has it.
  public let text: String
  public let url: URL
  // Its place in the note, in UTF-16 units, as UIKit counts.
  public let range: NSRange

  // The links in a note, in order. Only the schemes here are: the detector also finds those of other
  // apps, such as `tel`.
  public static func links(in note: String) -> [NoteLink] {
    detector.matches(in: note, range: NSRange(note.startIndex..., in: note))
      .compactMap { match in
        guard let url = match.url, let scheme = url.scheme?.lowercased(),
          ["http", "https", "mailto"].contains(scheme),
          let range = Range(match.range, in: note)
        else { return nil }
        return NoteLink(text: String(note[range]), url: url, range: match.range)
      }
  }

  private static let detector: NSDataDetector = {
    do {
      return try NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    } catch {
      preconditionFailure("The link detector is invalid: \(error)")
    }
  }()
}
