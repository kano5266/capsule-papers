/* a note's Markdown told apart for the editor: each stretch's kind and its marks, the marks set paler, never hidden */
import AppKit
import PapersCore

extension NoteMarkup {
  /// Unmarked when the language could not be loaded.
  @MainActor static func spans(_ text: String) -> [Span] {
    NoteText.language.flatMap { NoteReading.spans(text, in: $0) } ?? []
  }

  /* the reading view's and the editor's */
  static let highlight = NSColor(srgbRed: 250 / 255, green: 214 / 255, blue: 60 / 255, alpha: 0.45)

  static func attributes(_ kind: Kind, base: NSFont) -> [NSAttributedString.Key: Any] {
    let mono = NSFont.monospacedSystemFont(ofSize: base.pointSize - 1, weight: .regular)
    switch kind {
    case .heading(let level):
      let style: NSFont.TextStyle = level == 1 ? .title2 : level == 2 ? .title3 : .headline
      let size = NSFont.preferredFont(forTextStyle: style).pointSize
      return [.font: NSFont.systemFont(ofSize: size, weight: level <= 2 ? .semibold : .bold)]
    case .bold: return [.font: NSFont.systemFont(ofSize: base.pointSize, weight: .bold)]
    case .italic: return [.font: NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask)]
    case .code, .math: return [.font: mono]
    case .link: return [.foregroundColor: NSColor.controlAccentColor]
    case .highlight: return [.backgroundColor: highlight]
    case .mark: return [.foregroundColor: NSColor.tertiaryLabelColor]
    }
  }
}
