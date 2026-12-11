/* a note's math, drawn by SwaTex: KaTeX's rules and fonts, so a formula reads as on the desk, and native, so the card's
   scroll and header stay the system's */
import AppKit
import SwiftUI
import SwaTex
import SwaTexRender
import PapersCore

enum NoteMath {
  /// A line's words as the language read them, its math drawn in place.
  static func text(_ line: NoteLine, size: CGFloat) -> Text {
    line.reduce(Text(verbatim: "")) { t, run in
      switch run {
      case .words(let s, let style): return Text("\(t)\(Text(words(s, style)))")
      case .math(let raw, let display):
        let tex = raw.trimmingCharacters(in: .whitespaces)
        guard let (image, depth) = picture(tex, size: size, display: display) else {
          let mark = display ? "$$" : "$"
          return Text("\(t)\(source(mark + tex + mark, size: size))")
        }
        return Text("\(t)\(Text(Image(nsImage: image)).baselineOffset(-depth))")
      }
    }
  }

  /* the intents Foundation's own Markdown reading gives, which Text draws */
  private static func words(_ s: String, _ style: NoteStyle) -> AttributedString {
    var a = AttributedString(s)
    var intent: InlinePresentationIntent = []
    if style.bold { intent.insert(.stronglyEmphasized) }
    if style.italic { intent.insert(.emphasized) }
    if style.code { intent.insert(.code) }
    if style.struck { intent.insert(.strikethrough) }
    if !intent.isEmpty { a.inlinePresentationIntent = intent }
    if let link = style.link, let url = URL(string: link) { a.link = url }
    if let tone = style.highlight { a.backgroundColor = Color(nsColor: tones[tone] ?? NoteMarkup.highlight) }
    return a
  }
  private static let tones = LiveStyle().tones

  /* made smaller to fit the card, never larger */
  struct Block: View {
    let tex: String
    var body: some View {
      let size = NSFont.preferredFont(forTextStyle: .body).pointSize
      if let (image, _) = NoteMath.picture(tex, size: size * 1.1, display: true) {
        Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
          .frame(maxWidth: image.size.width)
          .frame(maxWidth: .infinity)
          .padding(.vertical, 4)
      } else {
        NoteMath.source("$$" + tex + "$$", size: size).frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  static func source(_ tex: String, size: CGFloat) -> Text {
    Text(verbatim: tex).font(.system(size: size * 0.92, design: .monospaced))
  }

  /* a template picture, so it takes the text's colour; and how far it reaches below the baseline */
  private static let drawn = NSCache<NSString, Drawn>()
  private final class Drawn { let image: NSImage, depth: CGFloat; init(_ i: NSImage, _ d: CGFloat) { image = i; depth = d } }

  static func picture(_ tex: String, size: CGFloat, display: Bool) -> (NSImage, CGFloat)? {
    let key = "\(display ? "D" : "T")\(size)|\(tex)" as NSString
    if let d = drawn.object(forKey: key) { return (d.image, d.depth) }
    guard let list = try? SwaTexEngine.displayList(for: tex, style: display ? .display : .text, color: .black) else { return nil }
    let options = RenderOptions(fontSize: size, padding: 1)   /* a point round it: a glyph may reach past its box */
    guard let cg = SwaTexRender.ImageRenderer.image(for: list, options: options, displayScale: 2) else { return nil }
    let m = DisplayListRenderer.metrics(for: list, options: options)
    let image = NSImage(cgImage: cg, size: NSSize(width: m.width, height: m.height))
    image.isTemplate = true
    let d = Drawn(image, m.height - m.baseline)
    drawn.setObject(d, forKey: key)
    return (d.image, d.depth)
  }
}
