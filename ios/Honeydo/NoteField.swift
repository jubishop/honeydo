import HoneydoKit
import SwiftUI

// The form's note, whose links open with a tap. SwiftUI's own field shows none.
struct NoteField: View {
  @Bindable var model: TaskFormModel
  @Environment(\.openURL) private var openURL

  var body: some View {
    NoteEditor(text: $model.draft.note) { link in
      openURL(link.url) { isOpen in
        if !isOpen { model.failed(toOpen: link) }
      }
    }
  }
}

private struct NoteEditor: UIViewRepresentable {
  @Binding var text: String
  let open: (NoteLink) -> Void

  func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

  func makeUIView(context: Context) -> NoteTextView {
    let view = NoteTextView()
    view.delegate = context.coordinator
    return view
  }

  func updateUIView(_ view: NoteTextView, context: Context) {
    context.coordinator.text = $text
    view.open = open
    view.editsOnAnyTap = context.environment.accessibilityVoiceOverEnabled
    view.show(text)
  }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    uiView view: NoteTextView,
    context: Context
  ) -> CGSize? {
    guard let width = proposal.width, width.isFinite else { return nil }
    let size = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
    // Whole points, as SwiftUI's own field takes.
    return CGSize(width: width, height: size.height.rounded(.up))
  }

  final class Coordinator: NSObject, UITextViewDelegate {
    var text: Binding<String>

    init(text: Binding<String>) { self.text = text }

    func textViewDidChange(_ view: UITextView) {
      text.wrappedValue = view.text
      (view as? NoteTextView)?.showPlaceholder()
    }

    func textViewDidBeginEditing(_ view: UITextView) {
      // The tap that begins editing goes on to place the cursor, but at the note's end once the text's
      // attributes have changed.
      Task {
        if view.isFirstResponder { (view as? NoteTextView)?.showLinks([]) }
      }
    }

    func textViewDidEndEditing(_ view: UITextView) {
      (view as? NoteTextView)?.showLinks(NoteLink.links(in: view.text))
    }
  }
}

// A note's text. Until someone edits it, a tap on one of its links opens that, and a tap anywhere else
// puts the cursor there. While they do, it is all text.
final class NoteTextView: UITextView {
  var open: (NoteLink) -> Void = { _ in }
  // Whether a tap on a link edits the text too, as VoiceOver's has to. It taps the note's start, link or
  // not, and offers the links as actions.
  var editsOnAnyTap = false
  private var links: [NoteLink] = []
  private let linkTaps = LinkTaps()
  private let placeholder = UILabel()

  init() {
    super.init(frame: .zero, textContainer: nil)
    backgroundColor = .clear
    font = .preferredFont(forTextStyle: .body)
    adjustsFontForContentSizeCategory = true
    // The form scrolls instead.
    isScrollEnabled = false
    textContainerInset = .zero
    textContainer.lineFragmentPadding = 0
    accessibilityLabel = "Note"
    placeholder.text = accessibilityLabel
    placeholder.font = font
    placeholder.adjustsFontForContentSizeCategory = true
    placeholder.textColor = .placeholderText
    addSubview(placeholder)
    let tap = UITapGestureRecognizer(target: self, action: #selector(openLink))
    tap.delegate = linkTaps
    addGestureRecognizer(tap)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("Only code makes this view") }

  // Shows a note, unless it is the one here, as while someone types it.
  func show(_ note: String) {
    guard text != note else { return }
    text = note
    showLinks(isFirstResponder ? [] : NoteLink.links(in: note))
    showPlaceholder()
  }

  // Shows the placeholder only while the note is empty.
  func showPlaceholder() { placeholder.isHidden = !text.isEmpty }

  override func layoutSubviews() {
    super.layoutSubviews()
    let height = placeholder.sizeThatFits(bounds.size).height
    placeholder.frame = CGRect(x: 0, y: 0, width: bounds.width, height: height)
  }

  // Makes these the text's links, and the rest of it plain.
  func showLinks(_ links: [NoteLink]) {
    self.links = links
    textStorage.beginEditing()
    let all = NSRange(location: 0, length: textStorage.length)
    textStorage.removeAttribute(.underlineStyle, range: all)
    textStorage.addAttribute(.foregroundColor, value: UIColor.label, range: all)
    for link in links {
      textStorage.addAttributes(
        [
          .foregroundColor: UIColor(Color.accentColor),
          .underlineStyle: NSUnderlineStyle.single.rawValue,
        ],
        range: link.range
      )
    }
    textStorage.endEditing()
    // What is typed after a link would look like one.
    typingAttributes[.foregroundColor] = UIColor.label
    typingAttributes[.underlineStyle] = nil
    accessibilityCustomActions = links.map { link in
      UIAccessibilityCustomAction(name: "Open \(link.text)") { [weak self] _ in
        self?.open(link)
        return true
      }
    }
  }

  fileprivate func link(at point: CGPoint) -> NoteLink? {
    guard let textLayoutManager, let content = textLayoutManager.textContentManager else {
      return nil
    }
    return links.first { link in
      guard
        let start = content.location(content.documentRange.location, offsetBy: link.range.location),
        let end = content.location(start, offsetBy: link.range.length),
        let range = NSTextRange(location: start, end: end)
      else { return false }
      var isHit = false
      // Each line that the link is on, without the space left at its end.
      textLayoutManager.enumerateTextSegments(
        in: range,
        type: .standard,
        options: .rangeNotRequired
      ) { _, frame, _, _ in
        isHit = frame.contains(point)
        return !isHit
      }
      return isHit
    }
  }

  @objc private func openLink() {
    guard let link = linkTaps.link else { return }
    open(link)
  }
}

// Takes a tap on a link before the text view can put the cursor there. The text view is the delegate of
// its own gestures, so this can't be its work.
private final class LinkTaps: NSObject, UIGestureRecognizerDelegate {
  // The one that the last such tap began on.
  private(set) var link: NoteLink?

  func gestureRecognizer(_ tap: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
    guard let note = tap.view as? NoteTextView, !note.editsOnAnyTap,
      let link = note.link(at: touch.location(in: note))
    else { return false }
    self.link = link
    return true
  }

  func gestureRecognizer(
    _ tap: UIGestureRecognizer,
    shouldBeRequiredToFailBy other: UIGestureRecognizer
  ) -> Bool {
    other is UITapGestureRecognizer && other.view === tap.view
  }
}
