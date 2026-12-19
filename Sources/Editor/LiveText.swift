/* a note written live: the desk's own rules run unchanged in JavaScriptCore against a stand-in for CodeMirror
   (live-host.js) that hands back each decoration as data, as vim.js runs against adapter.js. view.isLive = true the
   note dressed; false: its source (`paintSource`, the app's) view.math = { tex, size, display in … (image, depth below
   the baseline) } */
import AppKit
import JavaScriptCore

/* ---------- the rules, in JavaScriptCore ---------- */

/// Read from the app's Resources/live; missing, every note is its source.
@MainActor package final class LiveRules {
  package static let shared = LiveRules()
  private let context = JSContext()!
  private(set) var ready = false

  /// For Notes, whose band shows the note's tags in the YAML head's place; set before a note is dressed.
  package func foldHead(_ on: Bool) { context.evaluateScript("var __liveFoldHead = \(on);") }

  private init() {
    context.exceptionHandler = { _, e in FileHandle.standardError.write("live: \(e?.toString() ?? "?")\n".data(using: .utf8)!) }
    context.evaluateScript("var window = this;")
    for name in ["escape-html", "contract", "entities", "language", "notes-document", "live", "live-host"] {
      guard let url = Bundle.main.url(forResource: name, withExtension: "js", subdirectory: "live"),
            let source = try? String(contentsOf: url, encoding: .utf8) else { return }
      context.evaluateScript(source, withSourceURL: url)
    }
    ready = context.objectForKeyedSubscript("__live")?.isObject == true
    prism()
  }

  /* Prism, the desk's highlighter; missing, a listing is drawn uncoloured */
  private func prism() {
    guard ready, let dir = Bundle.main.url(forResource: "prism", withExtension: nil, subdirectory: "live"),
          let core = try? String(contentsOf: dir.appendingPathComponent("prism-core.min.js"), encoding: .utf8) else { return }
    context.evaluateScript("var Prism = { manual: true, disableWorkerMessageHandler: true };")
    context.evaluateScript(core)
    if let auto = try? String(contentsOf: dir.appendingPathComponent("prism-autoloader.min.js"), encoding: .utf8),
       let re = try? NSRegularExpression(pattern: #"var e=(\{.*?\}),a=(\{.*?\})"#),
       let m = re.firstMatch(in: auto, range: NSRange(auto.startIndex..., in: auto)),
       let deps = Range(m.range(at: 1), in: auto), let aliases = Range(m.range(at: 2), in: auto) {
      context.evaluateScript("var __prismDeps = \(auto[deps]); var __prismAliases = \(auto[aliases]);")
    }
    let read: @convention(block) (String) -> String? = { name in
      guard !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else { return nil }
      return try? String(contentsOf: dir.appendingPathComponent("components/prism-\(name).min.js"), encoding: .utf8)
    }
    context.setObject(read, forKeyedSubscript: "__prism" as NSString)
  }

  /// Empty where Prism or the language is missing.
  func tokens(_ code: String, _ lang: String) -> [(String, String?)] {
    guard ready, let live = context.objectForKeyedSubscript("__live"),
          let json = live.invokeMethod("tokens", withArguments: [code, lang.lowercased()])?.toString(),
          let list = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[Any]] else { return [] }
    return list.compactMap { e in (e.first as? String).map { ($0, e.count > 1 ? e[1] as? String : nil) } }
  }

  package struct Deco: Decodable {
    package let from: Int, to: Int, kind: String, cls: String?, block: Bool, style: String?, tone: String?
    package let widget: Widget?
    package struct Widget: Decodable {
      package let type: String; package let tex: String?; package let mark: String?; package let depth: Int?; package let n: Int?; package let done: Bool?; package let obj: String?; package let src: String?
      package let text: String?; package let lang: String?; package let alt: String?; package let height: String?; package let raw: String?   /* an object's: a listing's, a picture's, its own lines */
      package let keys: [String]?, locators: [String]?   /* a citation's, a locator "" where a key has none */
    }
    var classes: [String] { (cls ?? "").split(separator: " ").map(String.init) }
  }

  package func decorate(_ view: Int, _ text: String, _ selection: NSRange) -> [Deco] {
    guard ready, let live = context.objectForKeyedSubscript("__live"),
          let json = live.invokeMethod("decorate", withArguments: [view, text, selection.location, NSMaxRange(selection)])?.toString() else { return [] }
    return (try? JSONDecoder().decode([Deco].self, from: Data(json.utf8))) ?? []
  }

  /// The rules keep the text they were last given and apply the edit to it, so only the edit crosses, not the whole
  /// note. `edit`: from, to in the old text, to in the new; nil when what they keep is not this text.
  package struct Updated: Decodable { package let edit: [Int]; package let spans: [[Int]]; package let decos: [Deco] }
  func update(_ view: Int, _ text: NSString, _ selection: NSRange, edited: (from: Int, to: Int, delta: Int)) -> (edit: (from: Int, oldTo: Int, newTo: Int), spans: [NSRange], decos: [Deco])? {
    guard edited.from >= 0, edited.to >= edited.from, edited.to <= text.length else { return nil }
    let inserted = text.substring(with: NSRange(location: edited.from, length: edited.to - edited.from))
    let lines = text.lineRange(for: NSRange(location: edited.from, length: edited.to - edited.from))
    guard ready, let live = context.objectForKeyedSubscript("__live"),
          let json = live.invokeMethod("update", withArguments: [view, text.length, selection.location, NSMaxRange(selection), edited.from, edited.to, edited.delta,
                                                                 inserted, text.substring(with: lines), lines.location])?.toString(),
          let r = try? JSONDecoder().decode(Updated.self, from: Data(json.utf8)), r.edit.count == 3 else { return nil }
    return ((r.edit[0], r.edit[1], r.edit[2]), r.spans.compactMap { $0.count == 2 ? NSRange(location: $0[0], length: $0[1] - $0[0]) : nil }, r.decos)
  }

  /// The text is the one the rules were last given or brought to, not handed over again: its length checks it.
  struct Restyled: Decodable { package let spans: [[Int]]; package let decos: [Deco] }
  func restyle(_ view: Int, length: Int, from was: NSRange, to now: NSRange) -> (spans: [NSRange], decos: [Deco])? {
    guard ready, let live = context.objectForKeyedSubscript("__live"),
          let json = live.invokeMethod("restyle", withArguments: [view, length, was.location, NSMaxRange(was), now.location, NSMaxRange(now)])?.toString(),
          let r = try? JSONDecoder().decode(Restyled.self, from: Data(json.utf8)) else { return nil }
    return (r.spans.compactMap { $0.count == 2 ? NSRange(location: $0[0], length: $0[1] - $0[0]) : nil }, r.decos)
  }

  /// Its text kept and read by the rules, nothing dressed yet.
  func begin(_ view: Int, _ text: String, _ selection: NSRange) -> Bool {
    guard ready, let live = context.objectForKeyedSubscript("__live"),
          let ok = live.invokeMethod("begin", withArguments: [view, text, selection.location, NSMaxRange(selection)]) else { return false }
    return ok.toBool()
  }
  /// Widened to whole paragraphs and objects; nil when the text the rules keep is not this one.
  func part(_ view: Int, length: Int, _ selection: NSRange, from: Int, to: Int) -> (spans: [NSRange], decos: [Deco])? {
    guard ready, let live = context.objectForKeyedSubscript("__live"),
          let json = live.invokeMethod("part", withArguments: [view, length, selection.location, NSMaxRange(selection), from, to])?.toString(),
          let r = try? JSONDecoder().decode(Restyled.self, from: Data(json.utf8)) else { return nil }
    return (r.spans.compactMap { $0.count == 2 ? NSRange(location: $0[0], length: $0[1] - $0[0]) : nil }, r.decos)
  }

  /// The rules' context, for another reader of their language: a script of the app's own in Resources/live evaluated in
  /// it once; nil when the rules or the script are missing.
  package func context(with script: String) -> JSContext? {
    guard ready else { return nil }
    if let loaded = scripts[script] { return loaded ? context : nil }
    guard let url = Bundle.main.url(forResource: script, withExtension: "js", subdirectory: "live"),
          let source = try? String(contentsOf: url, encoding: .utf8) else { scripts[script] = false; return nil }
    context.evaluateScript(source, withSourceURL: url)
    scripts[script] = true
    return context
  }
  private var scripts: [String: Bool] = [:]
  package func keptText(_ view: Int) -> String? {
    guard ready, let live = context.objectForKeyedSubscript("__live"), let t = live.invokeMethod("text", withArguments: [view]), t.isString else { return nil }
    return t.toString()
  }

  /// Each view's text and parse kept apart in the rules (live-host.js) by an id of the view's.
  private var lastView = 0
  func newView() -> Int { lastView += 1; return lastView }
  func release(_ view: Int) { _ = context.objectForKeyedSubscript("__live")?.invokeMethod("release", withArguments: [view]) }
}

/* ---------- the look ---------- */

/// By default Papers' note as it reads (NoteText).
package struct LiveStyle {
  package init() {}
  package var body = NSFont.preferredFont(forTextStyle: .body)
  package var headings: [NSFont] = [NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .title2).pointSize, weight: .semibold),
                            NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .title3).pointSize, weight: .semibold),
                            NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .headline).pointSize, weight: .semibold)]
  package var code = NSFont.monospacedSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .regular)
  package var ink = NSColor.labelColor, faint = NSColor.secondaryLabelColor, markup = NSColor.tertiaryLabelColor
  package var link = NSColor.linkColor
  var highlight = NSColor(srgbRed: 250 / 255, green: 214 / 255, blue: 60 / 255, alpha: 0.45)   /* the highlighter's yellow */
  /* the language's tones (==words=={tone=pink}); amber, or a tone not here, is the yellow */
  package var tones: [String: NSColor] = ["pink": NSColor.systemPink.withAlphaComponent(0.3), "green": NSColor.systemGreen.withAlphaComponent(0.3),
                                  "cyan": NSColor.systemCyan.withAlphaComponent(0.3), "lavender": NSColor.systemPurple.withAlphaComponent(0.25),
                                  "sky": NSColor.systemBlue.withAlphaComponent(0.22)]
  /* code's, a listing's, a table's: as SwiftUI's .quaternary.opacity(0.6) */
  var ground = NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.06) : NSColor(white: 0, alpha: 0.06) }
  var quoteBar = NSColor.quaternaryLabelColor
  package var indent: CGFloat = 16          /* a list's level */
  package var mark: CGFloat = 18            /* a list item's mark: its bullet, number or box, and the room after it */
  package var quote: CGFloat = 10
  package var blank: CGFloat = 6            /* a blank line: the room between two things */
  package var aboveHeading: [CGFloat] = [2, 10, 10]
  package var lineSpacing: CGFloat = 2
  package var roundTasks = false
  package var bullet = NSColor.secondaryLabelColor
  package var quoteFont: NSFont? = nil, quoteInk: NSColor? = nil
  package var underlineLinks = true
  package var radius: CGFloat = 8
  /// A picture's corners: a figure's and one in the words.
  package var pictureRadius: CGFloat = 0
  package var columnRules = true
  /// No frame and no fill: a line under the head, hairlines between rows.
  package var openTables = false
  /// nil: the body's.
  package var tableFont: NSFont? = nil
  /* a listing's: nil fill the ground; `codeLine` a share of the code's size, nil the font's own */
  package var codeGround: NSColor? = nil
  package var codePad = NSSize(width: 12, height: 12)
  package var codeLine: CGFloat? = nil
  package var cellPad = NSSize(width: 9, height: 5)
  /// A column of at most this width, centred; nil: the view's width.
  package var column: CGFloat? = nil

  func heading(_ level: Int) -> NSFont { headings[min(max(level, 1), headings.count) - 1] }
}

/* ---------- the view ---------- */

extension NSAttributedString.Key {
  static let liveHidden = NSAttributedString.Key("plain.live.hidden")   /* markup not shown */
  static let liveWidget = NSAttributedString.Key("plain.live.widget")   /* a widget's place: its first character */
}

open class LiveTextView: AnchoredTextView {
  package let rulesView = LiveRules.shared.newView()
  deinit { let id = rulesView; DispatchQueue.main.async { LiveRules.shared.release(id) } }
  /* TextKit 1, non-contiguous: on five notes a keystroke 0.5 to 1 ms cheaper than on TextKit 2, and a long note opened
     2.5 times sooner, TextKit 2 laying it out whole. A subclass returning true runs on TextKit 2 */
  open override class var usesTextKit2: Bool { false }
  package var style = LiveStyle() { didSet { relive() } }
  open var isLive = true { didSet { if isLive != oldValue { relive() } } }
  /// (TeX, size, display) to an image (a template, drawn in the ink) and its depth below the baseline. Unset: a formula
  /// stays its source.
  package var math: ((String, CGFloat, Bool) -> (NSImage, CGFloat)?)?
  /// A paper's label for a key ("König et al. 2025"), nil for a key no paper has. Unset: a citation stays as written.
  package var cite: ((String) -> String?)?
  /// A click on a drawn citation's paper, with its key and its locator as written ("p. 4"), nil for none. Unset: the
  /// click puts the caret in it.
  package var openCite: ((String, String?) -> Void)?

  private struct Drawn {
    let widget: LiveRules.Deco.Widget; let size: NSSize; let depth: CGFloat; let image: NSImage?
    var cite: [(label: String, known: Bool)]? = nil, font: NSFont? = nil   /* a citation's labels, in its text's face */
  }
  private var widgets: [Int: Drawn] = [:]             /* by the character whose space it is drawn in */
  private var blocks: [(range: NSRange, image: NSImage, centred: Bool, found: ObjectMarks?)] = []   /* `found`: what a search found in a table or a listing */
  private var codes: [Int: String] = [:]          /* by its block's first character: what copy copies */
  private var shownBlocks: [Int: NSRect] = [:]   /* by its first character: kept across draws of a part of the view */
  private var hovered: Int? = nil, copied: Int? = nil
  /// The note's own folder; nil: a picture is its source.
  package var base: URL?
  /// The link to write, or nil (refused: the note not yet saved). Unset: a picture is pasted and dropped as the text
  /// view does.
  package var keepPicture: ((PictureIn) -> String?)? { didSet { registerForDraggedTypes([.fileURL, .png, .tiff, .string]) } }
  private var grounds: [NSRange] = []
  private var rules: [NSRange] = []                   /* the --- pause's lines */
  private var quotes: [NSRange] = []
  private var applying = false, queued = false
  /* what the note was last dressed for: a caret moved over it restyles only what it can change */
  private var edits = 0, dressedEdits = -1, dressedSelection = NSRange(location: 0, length: 0)
  private var dressedLive = false   /* the last dressing was the rules', not the source painted */
  /* every character edited since the note was dressed, one range [from, to) of the text as it is now, and how much
     longer the text is than then */
  private var edited: (from: Int, to: Int, delta: Int)?

  package override init(frame: NSRect) { super.init(frame: frame); setUpLive() }
  package override init(frame: NSRect, textContainer: NSTextContainer?) { super.init(frame: frame, textContainer: textContainer); setUpLive() }
  public required init?(coder: NSCoder) { fatalError("made in code") }
  private func setUpLive() {
    /* with contiguous layout an edit laid out again the glyphs of everything after it, 8 to 29 ms for one character on
       a long note (docs/LIVE-VIEW-STUDY.md) */
    if textLayoutManager == nil { layoutManager?.allowsNonContiguousLayout = true }
    font = style.body
    typingAttributes = [.font: style.body, .foregroundColor: style.ink]
  }

  private var laidWidth: CGFloat = 0, widthWork: DispatchWorkItem?
  /// The text's room at the sides when it is a column (style.column): the view's own inset otherwise.
  package var sideInset: CGFloat = 21
  /* a column keeps its own width, the right side taking the odd point: taken from two sides rounded to whole points it
     went from the column less one to the column plus one every two points a card grew, a line at the edge folding and
     back. The container's tracking stays off while it holds one, since any inset set, even its height, tracks it again */
  private var holdsColumn = false
  package func placeColumn() {
    guard isLive, let c = textContainer else { return }
    guard let column = style.column else {
      if holdsColumn { holdsColumn = false; c.widthTracksTextView = true }
      if textContainerInset.width != sideInset { textContainerInset = NSSize(width: sideInset, height: textContainerInset.height) }
      return
    }
    holdsColumn = true
    c.widthTracksTextView = false
    let side = max(sideInset, ((bounds.width - column) / 2).rounded()), w = max(0, min(column, bounds.width - 2 * sideInset))
    if textContainerInset.width != side { textContainerInset = NSSize(width: side, height: textContainerInset.height) }
    if c.size.width != w { c.size = NSSize(width: w, height: c.size.height) }
  }
  /* the text told its width only once the column is placed: following the view's width first, every frame of a card's
     slide laid the whole note out twice. The objects drawn again a moment after the last change of width: a whole note
     restyled a frame stalled Notes' sidebar slide */
  open override func setFrameSize(_ s: NSSize) {
    let tracks = textContainer?.widthTracksTextView == true
    if tracks { textContainer?.widthTracksTextView = false }
    super.setFrameSize(s)
    placeColumn()
    if tracks, !holdsColumn, let c = textContainer {
      let w = max(0, s.width - 2 * textContainerInset.width)
      if abs(c.size.width - w) > 0.5 { c.size = NSSize(width: w, height: c.size.height) }
      c.widthTracksTextView = true
    }
    let w = textContainer?.size.width ?? s.width
    guard abs(w - laidWidth) > 1 else { return }
    laidWidth = w
    guard isLive, !blocks.isEmpty else { layOutWhole(after: 0.12); return }
    widthWork?.cancel()
    let work = DispatchWorkItem { [weak self] in self?.relive() }
    widthWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
  }

  /// The note's source as the app paints it when it is not written live.
  open func paintSource(_ storage: NSTextStorage) {
    storage.setAttributes([.font: style.body, .foregroundColor: style.ink], range: NSRange(location: 0, length: storage.length))
  }

  /* the rules run at once for a selection, so that a mark the cursor reaches is shown before it is drawn; a turn later
     for an edit. A keystroke is an edit and then the caret it moves, and the selection's run dresses the edit too, so
     the edit's queued run is let go */
  open override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
    super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
    /* nothing restyled while an input method composes (Japanese): a restyle sets every attribute of its lines anew, the
       marked text's underline with them, and moves what the input method holds */
    guard isLive && !applying && !hasMarkedText() else { return }
    if !queued, dressedEdits == edits, restyle(from: dressedSelection, to: selectedRange()) { return }
    queued = false
    redress()
  }
  open override func textStorage(_ storage: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions, range: NSRange, changeInLength delta: Int) {
    super.textStorage(storage, didProcessEditing: mask, range: range, changeInLength: delta)
    if mask.contains(.editedCharacters) {
      edits += 1
      /* the edit replaced [loc, loc + length - delta) of the text before it with [loc, loc + length) */
      let loc = range.location, newEnd = NSMaxRange(range), oldEnd = newEnd - delta
      if let e = edited {
        func map(_ x: Int, _ inside: Int) -> Int { x <= loc ? x : x >= oldEnd ? x + delta : inside }
        edited = (min(map(e.from, loc), loc), max(map(e.to, newEnd), newEnd), e.delta + delta)
      } else { edited = (loc, newEnd, delta) }
    }
    guard mask.contains(.editedCharacters), !applying, !queued else { return }
    queued = true
    DispatchQueue.main.async { [weak self] in
      guard let self, self.queued else { return }   /* a selection's run since has dressed it */
      self.queued = false
      if self.hasMarkedText() { return }   /* composing: the commit's own edit dresses it */
      self.redress()
    }
  }
  /* a composition accepted as it stands ends with no edit of its own */
  public override func unmarkText() {
    super.unmarkText()
    if isLive && !applying && dressedEdits != edits { queued = false; redress() }
  }

  /* read from the line's newline, which carries the line's style and never a mark's, so that what is composed in a
     heading shows at the heading's size before it is committed */
  private func lineTyping() -> [NSAttributedString.Key: Any] {
    let plain: [NSAttributedString.Key: Any] = [.font: style.body, .foregroundColor: style.ink]
    guard isLive, let ts = textStorage, ts.length > 0 else { return plain }
    let ns = ts.string as NSString, at = min(selectedRange().location, ns.length)
    let line = ns.lineRange(for: NSRange(location: at, length: 0))
    guard line.length > 0, ns.character(at: NSMaxRange(line) - 1) == 10 else { return plain }
    let a = ts.attributes(at: NSMaxRange(line) - 1, effectiveRange: nil)
    var out = plain
    for k: NSAttributedString.Key in [.font, .paragraphStyle, .foregroundColor] { if let v = a[k] { out[k] = v } }
    if (out[.foregroundColor] as? NSColor) == NSColor.clear { out[.foregroundColor] = style.ink }   /* a drawn object's lines */
    return out
  }

  /// The text system moves the selection in the middle of a replacement, where a restyle would dress the whole note
  /// before the caller dresses it again: the replacement is made with restyling held.
  package func setText(_ text: String) {
    applying = true
    /* put in plain at once: put in and then set plain, the fonts were fixed twice and the view resized twice, the text
       view laying out the screen's plain text at each (a long note reopened in 53 ms, 27 of them these) */
    if isLive, let ts = textStorage {
      ts.setAttributedString(NSAttributedString(string: text, attributes: [.font: style.body, .foregroundColor: style.ink, .paragraphStyle: paragraph()]))
      putPlain = true
    } else { string = text }
    setSelectedRange(NSRange(location: 0, length: 0))   /* the text system leaves the caret at the end */
    applying = false
    putIn = true
    relive()
  }

  /* a note dressed a part at a time, what is shown first, so that a long note opens in the time of its first screen. A
     note just put in is dressed from the top down and never left plain above what is shown, which would move as the
     lines above took their heights (TextKit 1 scrolls by what they change, but by its estimates: 300 to 1,400 pt over a
     long note) */
  private var undressed = IndexSet()   /* since the note was put in or dressed whole */
  private var plain = false            /* what is not dressed yet is plain (the note put in), and lies below what is */
  private var putIn = false            /* plain throughout until it is dressed */
  private var putPlain = false         /* and put in with its attributes plain already */
  private var dressLink: CADisplayLink?
  private var quiet = false   /* the text view, resized by a part, does not scroll to the caret */
  public override func scrollRangeToVisible(_ range: NSRange) { if !quiet { super.scrollRangeToVisible(range) } }
  package var dressing: Bool { !undressed.isEmpty }

  open func relive() {
    guard let ts = textStorage, !applying else { return }
    let all = NSRange(location: 0, length: ts.length)
    /* edited since its dressing, what is kept by place (the objects drawn, the grounds) is not this text's */
    let fresh = putIn || dressedEdits != edits, wasPutIn = putIn, wasPlain = putIn && putPlain
    putIn = false; putPlain = false
    undressed = IndexSet(); plain = false; firstScreen = false
    dressedLive = isLive && LiveRules.shared.ready && LiveRules.shared.begin(rulesView, ts.string, selectedRange())
    applying = true
    if fresh || !dressedLive { widgets = [:]; blocks = []; grounds = []; rules = []; quotes = []; codes = [:] }
    if !dressedLive || wasPutIn && !wasPlain {
      ts.beginEditing()
      if dressedLive { ts.setAttributes([.font: style.body, .foregroundColor: style.ink, .paragraphStyle: paragraph()], range: all) } else { paintSource(ts) }
      ts.fixAttributes(in: all)   /* fonts for what a face lacks (Japanese in a heading's), here: a run during the text view's own edit is past its fixing */
      ts.endEditing()
      if let tlm = textLayoutManager {
        tlm.invalidateLayout(for: tlm.documentRange)
        if !dressedLive { tlm.ensureLayout(for: tlm.documentRange) }
      } else {
        layoutManager?.invalidateGlyphs(forCharacterRange: all, changeInLength: 0, actualCharacterRange: nil)
        layoutManager?.invalidateLayout(forCharacterRange: all, actualCharacterRange: nil)
      }
    }
    applying = false
    typingAttributes = lineTyping()
    dressedEdits = edits; dressedSelection = selectedRange(); edited = nil
    queued = false   /* the edit just dressed: a caret placed now is a caret move */
    guard dressedLive else { needsDisplay = true; stopDressing(); return }
    undressed = IndexSet(integersIn: 0..<ts.length)
    plain = wasPutIn
    firstScreen = true
    if placed { dressFirstScreen() }
    needsDisplay = true   /* marked before, the text view lays out what is shown plain, then again dressed */
    if undressed.isEmpty { stopDressing() } else { startDressing() }
  }

  /* only once the view is in a window at its width: dressed before it is placed, at no width, it is dressed again once
     placed, the objects drawn at the new width */
  private var firstScreen = false
  private var placed: Bool { window != nil && (textContainer?.size.width ?? 0) > 1 }
  private func dressFirstScreen() {
    guard firstScreen, let ts = textStorage else { return }
    firstScreen = false
    let ns = ts.string as NSString, caret = ns.lineRange(for: NSRange(location: min(dressedSelection.location, ns.length), length: 0))
    let from = plain ? 0 : min(caret.location, shown(in: visibleRect).location)
    let foot = visibleRect.maxY - textContainerOrigin.y
    var at = from
    while let i = undressed.integerGreaterThanOrEqualTo(at) {
      let run = undressed.rangeView.first { $0.contains(i) }!
      let part = NSRange(location: i, length: min(run.upperBound, i + Self.partLength) - i)
      dressPart(part, now: true)
      at = NSMaxRange(part)
      if NSMaxRange(caret) <= at, let b = box(of: NSRange(location: from, length: max(0, min(at, ns.length) - from))), b.maxY >= foot { break }
    }
    if undressed.isEmpty { stopDressing() }
  }
  public override func viewWillDraw() {
    if firstScreen && placed && !applying { dressFirstScreen() }
    super.viewWillDraw()   /* then the lines in view held where they were (Anchor.swift) */
  }

  /* the text the rules keep may be another view's (the rules are the app's): read again, what is dressed already kept.
     Dressed anew instead, two views dressing at once undid each other's every part and neither ever finished */
  private func dressPart(_ r: NSRange, now: Bool) {
    guard let ts = textStorage else { return }
    let n = ts.length, to = NSMaxRange(r) >= n ? n : max(r.location, NSMaxRange(r) - 1)
    var got = LiveRules.shared.part(rulesView, length: n, dressedSelection, from: r.location, to: to)
    if got == nil, LiveRules.shared.begin(rulesView, ts.string, dressedSelection) {
      got = LiveRules.shared.part(rulesView, length: n, dressedSelection, from: r.location, to: to)
    }
    guard let got else { undressed = IndexSet(); return }
    apply(ts, got.spans, got.decos, lay: now)
    dressed(got.spans)
  }
  /* whole lines, as apply takes them */
  private func dressed(_ spans: [NSRange]) {
    guard !undressed.isEmpty, let ns = textStorage?.string as NSString? else { return }
    let n = ns.length
    for s in spans {
      let a = min(max(0, s.location), n), l = ns.lineRange(for: NSRange(location: a, length: min(max(0, s.length) + 1, n - a)))
      undressed.remove(integersIn: l.location..<NSMaxRange(l))
    }
  }
  private func dressDown(to end: Int, shown: NSRange) {
    quiet = true
    defer { quiet = false }
    while plain, let i = undressed.first, i < end {
      let run = undressed.rangeView.first!
      let part = NSRange(location: i, length: min(run.upperBound, i + Self.partLength) - i)
      dressPart(part, now: meets(part, shown))
    }
  }

  @objc private func dressParts() {
    guard textStorage != nil, !undressed.isEmpty, isLive, dressedLive else { stopDressing(); return }
    guard dressedEdits == edits, !hasMarkedText() else { return }
    if firstScreen { if placed { dressFirstScreen() }; return }
    let start = CACurrentMediaTime()
    let s = shown(in: visibleRect)
    dressDown(to: NSMaxRange(s), shown: s)   /* scrolled past what is dressed */
    quiet = true
    defer { quiet = false }
    while !undressed.isEmpty && CACurrentMediaTime() - start < 0.003 {
      let part: NSRange
      if let i = undressed.integerGreaterThanOrEqualTo(s.location), let run = undressed.rangeView.first(where: { $0.contains(i) }) {
        part = NSRange(location: i, length: min(run.upperBound, i + Self.partLength) - i)
      } else if let i = undressed.integerLessThan(s.location), let run = undressed.rangeView.first(where: { $0.contains(i) }) {
        let a = max(run.lowerBound, i + 1 - Self.partLength); part = NSRange(location: a, length: i + 1 - a)
      } else { break }
      dressPart(part, now: meets(part, s))
    }
    if undressed.isEmpty { stopDressing() }
  }
  private static let partLength = 1500
  /* only while the view is in a window: the link holds its target, which would keep a view taken out from being let go */
  private func startDressing() {
    guard dressLink == nil, window != nil else { return }
    let link = displayLink(target: self, selector: #selector(dressParts))
    link.add(to: .main, forMode: .common)
    dressLink = link
  }
  private func stopDressing() {
    dressLink?.invalidate(); dressLink = nil
    if undressed.isEmpty { layOutWhole(after: 0) }
  }
  /* the whole note laid out once it is dressed, so that the scroll bar's thumb is the note's: TextKit 1's estimate of
     what it has not laid out is 14 to 70 % short on the user's notes, and laying a note out costs about 0.5 ms a 1,000
     characters. Above the limit (150 ms) the estimate is kept, as ArcMD keeps its own above 120,000 characters */
  private static let wholeLayoutLimit = 300_000
  private var wholeWork: DispatchWorkItem?
  private func layOutWhole(after delay: Double) {
    wholeWork?.cancel()
    let work = DispatchWorkItem { [weak self] in
      guard let self, self.undressed.isEmpty, self.placed, !self.isHiddenOrHasHiddenAncestor, self.textLayoutManager == nil,
            (self.textStorage?.length ?? 0) <= Self.wholeLayoutLimit, let lm = self.layoutManager, let tc = self.textContainer else { return }
      lm.ensureLayout(for: tc)
    }
    wholeWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
  }
  package func finishDressing() {
    quiet = true
    defer { quiet = false }
    while let run = undressed.rangeView.first, isLive, dressedLive {
      let before = undressed.count
      dressPart(NSRange(location: run.lowerBound, length: min(run.count, Self.partLength)), now: false)
      if undressed.count >= before { break }
    }
    undressed = IndexSet(); firstScreen = false
    stopDressing()
  }
  public override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    /* the frames counted by the window's display; none out of a window */
    stopDressing()
    if !undressed.isEmpty { startDressing() }
  }

  /// False when the rules cannot say; the whole note is dressed then.
  private func restyle(from was: NSRange, to now: NSRange) -> Bool {
    guard dressedLive, let ts = textStorage, LiveRules.shared.ready else { return false }
    /* the caret moved past what is dressed (a jump, a found place): dressed down to it before the view scrolls there */
    if plain, placed, let first = undressed.first, first <= NSMaxRange(now) {
      let rows = visibleRect.height / style.body.pointSize, perRow = (textContainer?.size.width ?? 800) / (style.body.pointSize * 0.4)
      dressDown(to: NSMaxRange(now) + Int(rows * min(perRow, 300)), shown: shown(in: visibleRect))
    }
    guard let got = LiveRules.shared.restyle(rulesView, length: ts.length, from: was, to: now) else { return false }
    if got.spans.isEmpty { typingAttributes = lineTyping() } else { apply(ts, got.spans, got.decos) }
    dressedSelection = now
    dressed(got.spans)
    return true
  }

  private func redress() {
    if !isLive, !applying, let ts = textStorage, let e = edited, repaintSource(ts, edited: e) {
      dressedEdits = edits; dressedSelection = selectedRange(); edited = nil
      return
    }
    if !update() { relive() }
  }
  /// `edited` as `textStorage(_:didProcessEditing:)` keeps it; false when only the whole text can be painted again
  /// (paintSource).
  open func repaintSource(_ storage: NSTextStorage, edited: (from: Int, to: Int, delta: Int)) -> Bool { false }
  /// False when the rules cannot say; the whole note is dressed then.
  private func update() -> Bool {
    /* the whole text replaced differs everywhere: dressed whole, not compared line by line */
    if let e = edited, let ts = textStorage, e.from == 0, e.to >= ts.length { return false }
    /* parts still to be dressed: what is kept by place is not wholly this text's */
    if !undressed.isEmpty { return false }
    guard dressedLive, isLive, !applying, let ts = textStorage, LiveRules.shared.ready, let e = edited,
          let got = LiveRules.shared.update(rulesView, ts.mutableString, selectedRange(), edited: e) else { return false }
    let (from, oldTo, newTo) = got.edit, delta = newTo - oldTo
    func moved(_ at: Int) -> Int? { at < from ? at : at >= oldTo ? at + delta : nil }
    func movedRange(_ r: NSRange) -> NSRange? { moved(r.location).map { NSRange(location: $0, length: r.length) } }
    widgets = Dictionary(uniqueKeysWithValues: widgets.compactMap { k, v in moved(k).map { ($0, v) } })
    codes = Dictionary(uniqueKeysWithValues: codes.compactMap { k, v in moved(k).map { ($0, v) } })
    blocks = blocks.compactMap { b in movedRange(b.range).map { ($0, b.image, b.centred, b.found) } }
    grounds = grounds.compactMap(movedRange); rules = rules.compactMap(movedRange); quotes = quotes.compactMap(movedRange)
    shownBlocks = Dictionary(uniqueKeysWithValues: shownBlocks.compactMap { k, v in moved(k).map { ($0, v) } })
    apply(ts, got.spans, got.decos)
    dressedEdits = edits; dressedSelection = selectedRange(); edited = nil
    return true
  }

  private func apply(_ ts: NSTextStorage, _ given: [NSRange], _ decos: [LiveRules.Deco], lay: Bool = true) {
    let ns = ts.string as NSString, n = ns.length
    let spans = given.map { s -> NSRange in
      /* a span ends before its last line's newline: taken too, so that a blank last line is in it */
      let a = min(max(0, s.location), n)
      return ns.lineRange(for: NSRange(location: a, length: min(max(0, s.length) + 1, n - a)))
    }
    func inSpans(_ at: Int) -> Bool { spans.contains { NSLocationInRange(at, $0) || (at == n && NSMaxRange($0) == n) } }
    applying = true
    defer { applying = false }
    let groundsBefore = runs(grounds)   /* one the restyle shortens or splits is redrawn whole */
    widgets = widgets.filter { !inSpans($0.key) }
    codes = codes.filter { !inSpans($0.key) }
    blocks.removeAll { inSpans($0.range.location) }
    grounds.removeAll { inSpans($0.location) }
    rules.removeAll { inSpans($0.location) }
    quotes.removeAll { inSpans($0.location) }
    /* the view not resized while its lines are restyled: TextKit, finding their layout gone, resizes the view to an
       estimate without them and back, and a layer-backed view resized redraws all of itself (900 pt a step against 218
       to 378) */
    func touches(_ run: NSRange) -> Bool { spans.contains { NSMaxRange(run) + 1 >= $0.location && run.location <= NSMaxRange($0) + 1 } }
    /* TextKit 2 redraws its own text, not what this view draws beside it */
    let tk2 = textLayoutManager
    let wereAt: [NSRect] = tk2 == nil ? [] : (spans + groundsBefore.filter(touches)).compactMap { box(of: $0) }
    let resizable = isVerticallyResizable
    isVerticallyResizable = false
    ts.beginEditing()
    dress(ts, decos, in: spans)
    for r in spans { ts.fixAttributes(in: r) }
    ts.endEditing()
    for r in spans {
      if let tk2, let tr = textRange(r) { tk2.invalidateLayout(for: tr); tk2.ensureLayout(for: tr); continue }
      layoutManager?.invalidateGlyphs(forCharacterRange: r, changeInLength: 0, actualCharacterRange: nil)
      layoutManager?.invalidateLayout(forCharacterRange: r, actualCharacterRange: nil)
      if lay { layoutManager?.ensureLayout(forCharacterRange: r) }   /* a part dressed out of sight: laid out where it is drawn */
    }
    isVerticallyResizable = resizable
    if resizable { sizeToFit() }   /* a restyle that does change the note's height (an object drawn taller) */
    typingAttributes = lineTyping()
    /* only the restyled lines marked, by character, with no layout forced: asking where they lie after a whole restyle
       lays the note out on the spot (325 ms for a caret move). Marking the whole view redraws every listing's image at
       each keystroke, about 7 ms on a short note */
    if tk2 != nil {
      /* if they changed height, everything under them on screen, which TextKit 2 moves by itself */
      let nowAt = (spans + runs(grounds).filter { touches($0) && NSMaxRange($0) <= n }).compactMap { box(of: $0) }
      let o = textContainerOrigin, moved = zip(wereAt, nowAt).contains { abs($0.maxY - $1.maxY) > 0.5 } || wereAt.count != nowAt.count
      for b in wereAt + nowAt { setNeedsDisplay(NSRect(x: 0, y: o.y + b.minY, width: bounds.width, height: b.height)) }
      if moved, let top = (wereAt + nowAt).map(\.minY).min() { setNeedsDisplay(NSRect(x: 0, y: o.y + top, width: bounds.width, height: max(0, visibleRect.maxY - o.y - top))) }
    } else if !lay {
      /* a part out of sight: marking it asks TextKit for its glyphs, which makes every glyph before it that a whole
         restyle let go */
    } else if let lm = layoutManager {
      spans.forEach { lm.invalidateDisplay(forCharacterRange: $0) }
      /* grounds on lines that follow one another are drawn as one shape, its corners where it meets the restyled lines */
      for run in groundsBefore + runs(grounds) where touches(run) && NSMaxRange(run) <= n { lm.invalidateDisplay(forCharacterRange: run) }
    } else { needsDisplay = true }
  }

  /// What this view draws beside the text (a listing's ground, 4 left of it; a ground's corners, 2 above and below)
  /// lies outside the text's own width, where the text system marks nothing.
  package func redrawArea(_ r: NSRect) -> NSRect { isLive ? NSRect(x: 0, y: r.minY - 4, width: bounds.width, height: r.height + 8) : r }
  open override func setNeedsDisplay(_ r: NSRect, avoidAdditionalLayout flag: Bool) { super.setNeedsDisplay(redrawArea(r), avoidAdditionalLayout: flag) }
  package var dressedSummary: String {
    let w = widgets.keys.sorted().map { k in "\(k):\(widgets[k]!.widget.type)\(widgets[k]!.widget.mark ?? "")\(widgets[k]!.widget.n ?? 0)\(widgets[k]!.widget.done == true)" }
    let b = blocks.map { "\($0.range)" }.sorted(), c = codes.keys.sorted().map(String.init)
    func ranges(_ a: [NSRange]) -> String { a.map { "\($0.location)+\($0.length)" }.sorted().joined(separator: " ") }
    return "widgets \(w.joined(separator: " "))\nblocks \(b.joined(separator: " "))\ncodes \(c.joined(separator: " "))\ngrounds \(ranges(grounds))\nquotes \(ranges(quotes))\nrules \(ranges(rules))"
  }

  /* `decos` the ones that start in `spans` */
  private func dress(_ ts: NSTextStorage, _ decos: [LiveRules.Deco], in spans: [NSRange]) {
    let ns = ts.string as NSString, length = ns.length
    for r in spans {
      ts.setAttributes([.font: style.body, .foregroundColor: style.ink, .paragraphStyle: paragraph()], range: r)
    }
    func lineRange(_ at: Int) -> NSRange { ns.lineRange(for: NSRange(location: min(at, max(0, length - 1)), length: 0)) }
    func size(_ at: Int) -> CGFloat { (at < length ? ts.attribute(.font, at: at, effectiveRange: nil) as? NSFont : nil)?.pointSize ?? style.body.pointSize }

    /* the lines a list item's mark is drawn on */
    let marked = Set(decos.filter { $0.kind == "replace" && $0.widget?.type == "MarkWidget" }.map { lineRange($0.from).location })

    for d in decos where d.kind == "line" && d.from < length {   /* the empty line after a last newline has no character to dress */
      let r = lineRange(d.from), c = d.classes
      guard r.location == d.from else { continue }
      let p = paragraph()
      if let h = c.first(where: { $0.hasPrefix("lv-h") }), let level = Int(h.dropFirst(4)) {
        ts.addAttribute(.font, value: style.heading(level), range: r)
        p.paragraphSpacingBefore = style.aboveHeading[min(level, style.aboveHeading.count) - 1]
      } else if c.contains("lv-li") {
        let depth = CGFloat(Int(d.style?.split(separator: ":").last?.trimmingCharacters(in: .whitespaces) ?? "") ?? 0)
        p.headIndent = depth * style.indent + style.mark
        let text = ns.substring(with: r), lead = text.prefix { $0 == " " || $0 == "\t" }
        if marked.contains(r.location) {
          p.firstLineHeadIndent = depth * style.indent
          if !lead.isEmpty { hide(ts, NSRange(location: r.location, length: (String(lead) as NSString).length)) }
        } else {
          /* the mark shown hangs, so that the words stand where they do beside a bullet */
          let mark = text.range(of: #"^\s*(?:[-*+]|\d+[.)])\s+(?:\[[ xX]\]\s+)?"#, options: .regularExpression).map { String(text[$0]) } ?? ""
          p.firstLineHeadIndent = max(0, p.headIndent - (mark as NSString).size(withAttributes: [.font: style.body]).width)
        }
        if c.contains("lv-done") { ts.addAttribute(.foregroundColor, value: style.faint, range: r) }
      } else if c.contains(where: { $0.hasPrefix("lv-quote") }) {
        p.firstLineHeadIndent = style.quote; p.headIndent = style.quote
        ts.addAttribute(.foregroundColor, value: style.quoteInk ?? style.faint, range: r)
        if let f = style.quoteFont { ts.addAttribute(.font, value: f, range: r) }
        quotes.append(r)
      } else if c.contains("lv-blank") {
        p.minimumLineHeight = style.blank; p.maximumLineHeight = style.blank
      } else if c.contains("lv-hr") {
        rules.append(r)
      } else if c.contains("lv-src") || c.contains("lv-meta") {
        ts.addAttribute(.font, value: style.code, range: r)
        grounds.append(r)
      }
      ts.addAttribute(.paragraphStyle, value: p, range: r)
    }

    /* a listing's source, the caret in it */
    let ns2 = ts.string as NSString
    for run in runs(grounds) where spans.contains(where: { NSIntersectionRange($0, run).length > 0 }) {
      let first = ns2.lineRange(for: NSRange(location: run.location, length: 0))
      let head = ns2.substring(with: first).trimmingCharacters(in: .whitespacesAndNewlines)
      guard head.hasPrefix("```") || head.hasPrefix("~~~") else { continue }
      let lang = String(head.drop(while: { $0 == "`" || $0 == "~" })).trimmingCharacters(in: .whitespaces).components(separatedBy: CharacterSet(charactersIn: " {")).first ?? ""
      ts.addAttribute(.foregroundColor, value: style.markup, range: first)
      let rest = NSRange(location: NSMaxRange(first), length: max(0, NSMaxRange(run) - NSMaxRange(first)))
      guard rest.length > 0 else { continue }
      var bodyRange = rest
      let lastLine = ns2.lineRange(for: NSRange(location: max(rest.location, NSMaxRange(rest) - 1), length: 0))
      let tail = ns2.substring(with: lastLine).trimmingCharacters(in: .whitespacesAndNewlines)
      if (tail.hasPrefix("```") || tail.hasPrefix("~~~")), lastLine.location >= rest.location {
        ts.addAttribute(.foregroundColor, value: style.markup, range: lastLine)
        bodyRange = NSRange(location: rest.location, length: lastLine.location - rest.location)
      }
      guard !lang.isEmpty, bodyRange.length > 0 else { continue }
      var at = bodyRange.location
      for (piece, type) in LiveRules.shared.tokens(ns2.substring(with: bodyRange), lang) {
        let n = (piece as NSString).length
        if let type, let c = Self.token(type), at + n <= NSMaxRange(bodyRange) { ts.addAttribute(.foregroundColor, value: c, range: NSRange(location: at, length: n)) }
        at += n
      }
    }

    for d in decos where d.kind == "mark" && d.to > d.from && d.to <= length {
      let r = NSRange(location: d.from, length: d.to - d.from), pt = size(d.from), font = ts.attribute(.font, at: d.from, effectiveRange: nil) as? NSFont ?? style.body
      switch d.cls ?? "" {
      case "b": ts.addAttribute(.font, value: converted(font, .boldFontMask), range: r)
      case "em": ts.addAttribute(.font, value: converted(font, .italicFontMask), range: r)
      case "s": ts.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: r)
      case "lv-code": ts.addAttributes([.font: NSFont.monospacedSystemFont(ofSize: pt * 0.92, weight: .regular), .backgroundColor: style.ground], range: r)
      case "hl": ts.addAttribute(.backgroundColor, value: d.tone.flatMap { style.tones[$0] } ?? style.highlight, range: r)
      case "lv-a":
        ts.addAttribute(.foregroundColor, value: style.link, range: r)
        if style.underlineLinks { ts.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: r) }
      case "lv-mark": ts.addAttribute(.foregroundColor, value: style.markup, range: r)
      case "lv-hr-text": ts.addAttribute(.foregroundColor, value: NSColor.clear, range: r)
      default:
        /* [words]{.big} and [words]{.small} */
        let step: CGFloat? = d.classes.contains("big") ? 1.2 : d.classes.contains("small") ? 0.8 : nil
        if let step { ts.enumerateAttribute(.font, in: r) { f, sub, _ in
          let f = f as? NSFont ?? font
          ts.addAttribute(.font, value: NSFont(descriptor: f.fontDescriptor, size: f.pointSize * step) ?? f, range: sub)
        } }
      }
    }

    for d in decos where d.kind == "replace" && d.to > d.from && d.to <= length {
      let r = NSRange(location: d.from, length: d.to - d.from)
      guard let w = d.widget else { hide(ts, r); continue }
      switch w.type {
      case "MarkWidget":
        place(ts, r, Drawn(widget: w, size: NSSize(width: style.mark, height: size(d.from)), depth: 0, image: nil))
      case "MathWidget":
        guard let tex = w.tex, let (img, depth) = math?(tex, size(d.from), false) else { continue }
        place(ts, r, Drawn(widget: w, size: img.size, depth: depth, image: img))
      case "PictureWidget":
        let width = max(80, (textContainer?.size.width ?? 400) - (textContainer?.lineFragmentPadding ?? 5) * 2 - 4)
        guard let img = picture(w.src, width) else { ts.addAttribute(.font, value: style.code, range: r); grounds.append(r); continue }
        /* below the baseline as the font's descender is below its ascender, so the line the font is grown to is no
           taller than the picture */
        let font = ts.attribute(.font, at: d.from, effectiveRange: nil) as? NSFont ?? style.body
        let depth = font.descender < 0 && font.ascender > 0 ? img.size.height * -font.descender / (font.ascender - font.descender) : 0
        place(ts, r, Drawn(widget: w, size: img.size, depth: depth, image: img))
      case "CiteWidget":
        guard let cite, let keys = w.keys, !keys.isEmpty else { continue }
        let font = ts.attribute(.font, at: d.from, effectiveRange: nil) as? NSFont ?? style.body
        let parts = keys.enumerated().map { i, k in
          let at = w.locators.flatMap { i < $0.count && !$0[i].isEmpty ? ", " + $0[i] : nil } ?? ""
          return cite(k).map { (label: $0 + at, known: true) } ?? (label: "@" + k + at, known: false)
        }
        place(ts, r, Drawn(widget: w, size: NSSize(width: citeWidth(parts, font), height: font.pointSize), depth: 0, image: nil, cite: parts, font: font))
      case "ObjWidget":
        let width = max(80, (textContainer?.size.width ?? 400) - (textContainer?.lineFragmentPadding ?? 5) * 2)
        if w.obj == "meta" { fold(ts, r) }
        else if w.obj == "formula", let tex = w.tex, let (img, _) = math?(tex, style.body.pointSize * 1.1, true) { block(ts, r, img, centred: true, found: ObjectMarks(whole: ())) }
        else if w.obj == "code", case let found = ObjectMarks(within: (ts.string as NSString).substring(with: r), w.text ?? ""),
                let img = listing(w.text ?? "", w.lang, width, found) { block(ts, r, img, centred: false, found: found); codes[r.location] = w.text ?? "" }
        else if w.obj == "table", let raw = w.raw, case let found = ObjectMarks(within: (ts.string as NSString).substring(with: r), raw),
                let img = table(raw, width, found) { block(ts, r, img, centred: false, found: found) }
        else if w.obj == "figure", let img = picture(w.src, width) { block(ts, r, img, centred: true, found: ObjectMarks(whole: ())) }
        else { ts.addAttribute(.font, value: style.code, range: r); grounds.append(r) }
      default: break
      }
    }
  }

  private func paragraph() -> NSMutableParagraphStyle { let p = NSMutableParagraphStyle(); p.lineSpacing = style.lineSpacing; return p }

  /* markup not shown, kept in the text: a tenth of a point in no colour, each character kerned back by its share of the
     run's width (after nodes-app/swift-markdown-engine: a kern applies to every character). By attributes alone:
     TextKit 2 has none of TextKit 1's glyph hooks */
  static let hiddenFont = NSFont.systemFont(ofSize: 0.1)
  /* made once: a dictionary the text storage has seen is merged faster than a new one (a whole restyle spent a third of
     its time on new ones) */
  private var hiddenAttributes: [String: (attributes: [NSAttributedString.Key: Any], width: CGFloat)] = [:]
  private func hide(_ ts: NSTextStorage, _ r: NSRange) {
    guard r.length > 0 else { return }
    let text = (ts.string as NSString).substring(with: r)
    let made = hiddenAttributes[text] ?? {
      let w = (text as NSString).size(withAttributes: [.font: Self.hiddenFont]).width
      let a: [NSAttributedString.Key: Any] = [.liveHidden: true, .font: Self.hiddenFont, .foregroundColor: NSColor.clear, .kern: -w / CGFloat(r.length)]
      if hiddenAttributes.count > 4000 { hiddenAttributes.removeAll() }
      hiddenAttributes[text] = (a, w); return (a, w)
    }()
    let width = made.width
    ts.addAttributes(made.attributes, range: r)
    /* the system's space between a Latin letter or digit and Japanese (an eighth of an em) is set by the characters
       that meet: a hidden run between them meets the Japanese at a tenth of a point, and the space comes out at that
       size; put back on its last character, so that 「6**か」 is set as 「6か」 is (each case within 0.02 pt of the text with
       its markup removed) */
    let ns = ts.string as NSString, after = NSMaxRange(r)
    if r.location > 0, after < ns.length, Self.latin(ns.character(at: r.location - 1)), Self.cjk(ns.character(at: after)),
       let f = ts.attribute(.font, at: after, effectiveRange: nil) as? NSFont {
      ts.addAttribute(.kern, value: -width / CGFloat(r.length) + autospace(f), range: NSRange(location: after - 1, length: 1))
    }
  }
  private static func latin(_ c: unichar) -> Bool { (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || (c >= 0xC0 && c <= 0x24F) }
  private static func cjk(_ c: unichar) -> Bool { (c >= 0x3040 && c <= 0x30FF) || (c >= 0x3400 && c <= 0x9FFF) || (c >= 0xF900 && c <= 0xFAFF) || (c >= 0xFF66 && c <= 0xFF9D) }
  private var autospaces: [NSFont: CGFloat] = [:]
  private func autospace(_ f: NSFont) -> CGFloat {
    if let s = autospaces[f] { return s }
    let w = { (s: String) in NSAttributedString(string: s, attributes: [.font: f]).size().width }
    let s = max(0, w("a字") - w("a") - w("字")); autospaces[f] = s; return s
  }

  /* made once: NSFontManager builds the font anew at every call (a fifth of a whole restyle's time) */
  private var convertedFonts: [NSFont: [UInt: NSFont]] = [:]
  private func converted(_ font: NSFont, _ trait: NSFontTraitMask) -> NSFont {
    if let f = convertedFonts[font]?[trait.rawValue] { return f }
    let f = NSFontManager.shared.convert(font, toHaveTrait: trait)
    if convertedFonts.count > 200 { convertedFonts.removeAll() }
    convertedFonts[font, default: [:]][trait.rawValue] = f
    return f
  }
  private var advances: [NSFont: [String: CGFloat]] = [:]
  private func advanceOf(_ character: String, _ font: NSFont) -> CGFloat {
    if let a = advances[font]?[character] { return a }
    let a = (character as NSString).size(withAttributes: [.font: font]).width
    if advances.count > 200 { advances.removeAll() }
    advances[font, default: [:]][character] = a
    return a
  }

  /* a drawing taller than the line (a formula) given room by its first character's font, made big enough to hold it
     above and below the baseline */
  private func place(_ ts: NSTextStorage, _ r: NSRange, _ d: Drawn) {
    widgets[r.location] = d
    let first = NSRange(location: r.location, length: 1)
    var font = ts.attribute(.font, at: r.location, effectiveRange: nil) as? NSFont ?? style.body
    if d.image != nil, font.ascender > 0, font.descender < 0 {
      let need = max(font.pointSize, (d.size.height - d.depth) * font.pointSize / font.ascender, d.depth * font.pointSize / -font.descender)
      if need > font.pointSize { font = NSFont(descriptor: font.fontDescriptor, size: need.rounded(.up)) ?? font }
    }
    let advance = advanceOf((ts.string as NSString).substring(with: first), font)
    let width = d.size.width + (d.image != nil ? 4 : 0)
    ts.addAttributes([.liveWidget: true, .font: font, .foregroundColor: NSColor.clear, .kern: width - advance], range: first)
    if r.length > 1 { hide(ts, NSRange(location: r.location + 1, length: r.length - 1)) }
  }

  private func block(_ ts: NSTextStorage, _ r: NSRange, _ image: NSImage, centred: Bool, found: ObjectMarks? = nil) {
    let ns = ts.string as NSString
    ts.addAttribute(.foregroundColor, value: NSColor.clear, range: r)
    var first = true
    /* their newlines too: a paragraph's style left on its newline is the text system's to settle, differently after a
       keystroke than after a restyle */
    ns.enumerateSubstrings(in: ns.lineRange(for: r), options: [.byLines, .substringNotRequired]) { _, line, enclosing, _ in
      let p = self.paragraph()
      if first { p.minimumLineHeight = image.size.height + 8; p.maximumLineHeight = image.size.height + 8; first = false }
      else { p.minimumLineHeight = 0.01; p.maximumLineHeight = 0.01; p.lineSpacing = 0 }
      ts.addAttribute(.paragraphStyle, value: p, range: enclosing)
    }
    if let found, found.whole { found.holds = !marks(in: r).isEmpty }
    if let found, let offset = found.offset {   /* drawn again as what is found in it changes */
      image.cacheMode = .never
      let base = r.location + offset
      found.marks = marks(in: r).map { NSRange(location: $0.location - base, length: $0.length) }
      found.current = markedPlace.flatMap { NSIntersectionRange($0, r).length > 0 ? NSRange(location: $0.location - base, length: $0.length) : nil }
    }
    blocks.append((r, image, centred, found))
  }

  /* the note's YAML head folded (LiveRules.foldHead) */
  private func fold(_ ts: NSTextStorage, _ r: NSRange) {
    let ns = ts.string as NSString
    ts.addAttribute(.foregroundColor, value: NSColor.clear, range: r)
    ns.enumerateSubstrings(in: ns.lineRange(for: r), options: [.byLines, .substringNotRequired]) { _, _, enclosing, _ in
      let p = self.paragraph()
      p.minimumLineHeight = 0.01; p.maximumLineHeight = 0.01; p.lineSpacing = 0; p.paragraphSpacingBefore = 0; p.paragraphSpacing = 0
      ts.addAttribute(.paragraphStyle, value: p, range: enclosing)
    }
  }

  /* ---------- the objects, drawn: each an image drawn as it is shown, so its colours follow the appearance ---------- */

  /* Prism in One Light by day and One Dark at night, the desk's pair */
  private func listing(_ code: String, _ lang: String?, _ width: CGFloat, _ found: ObjectMarks) -> NSImage? {
    let padX = style.codePad.width, padY = style.codePad.height, inner = width - padX * 2
    let para = NSMutableParagraphStyle()
    if let k = style.codeLine { para.minimumLineHeight = (style.code.pointSize * k).rounded(); para.maximumLineHeight = para.minimumLineHeight }
    let text = NSMutableAttributedString(string: code, attributes: [.font: style.code, .foregroundColor: style.ink, .paragraphStyle: para])
    if let lang, !lang.isEmpty {
      var at = 0
      for (piece, type) in LiveRules.shared.tokens(code, lang) {
        let n = (piece as NSString).length
        if let type, let c = Self.token(type), at + n <= text.length { text.addAttribute(.foregroundColor, value: c, range: NSRange(location: at, length: n)) }
        at += n
      }
    }
    let label = (lang?.isEmpty == false) ? NSAttributedString(string: lang!, attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .medium), .foregroundColor: NSColor.tertiaryLabelColor]) : nil
    /* the first line keeps clear of the language at the top right */
    if let label {
      let first = (code as NSString).lineRange(for: NSRange(location: 0, length: 0))
      let p = (para.mutableCopy() as! NSMutableParagraphStyle); p.tailIndent = -(label.size().width + 10 - padX + 8)
      text.addAttribute(.paragraphStyle, value: p, range: first)
    }
    let h = ceil(text.boundingRect(with: NSSize(width: inner, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height)
    found.rect = { r in
      let storage = NSTextStorage(attributedString: text), lm = NSLayoutManager(), tc = NSTextContainer(size: NSSize(width: inner, height: .greatestFiniteMagnitude))
      tc.lineFragmentPadding = 0; lm.addTextContainer(tc); storage.addLayoutManager(lm)
      let c = NSIntersectionRange(r, NSRange(location: 0, length: storage.length))
      guard c.length > 0 || r.location <= storage.length else { return nil }
      let g = lm.glyphRange(forCharacterRange: c, actualCharacterRange: nil)
      return lm.boundingRect(forGlyphRange: g, in: tc).offsetBy(dx: padX, dy: padY)
    }
    let ground = style.codeGround ?? style.ground
    return NSImage(size: NSSize(width: width, height: max(h, style.code.pointSize) + padY * 2), flipped: true) { r in
      let shape = NSBezierPath(roundedRect: r, xRadius: self.style.radius, yRadius: self.style.radius)
      ground.setFill(); shape.fill()
      found.marking(text, map: nil).draw(with: NSRect(x: padX, y: padY, width: inner, height: h), options: [.usesLineFragmentOrigin])
      if let label { let ls = label.size(); label.draw(at: NSPoint(x: r.maxX - 10 - ls.width, y: 5)) }
      return true
    }
  }
  /* One Light and One Dark. Made once a type: a dynamic colour made anew is another object, unequal to the first though
     it looks the same */
  private static var tokenColours: [String: NSColor?] = [:]
  private static func token(_ type: String) -> NSColor? {
    if let c = tokenColours[type] { return c }
    let c = makeToken(type)
    tokenColours[type] = c
    return c
  }
  private static func makeToken(_ type: String) -> NSColor? {
    func hsl(_ h: CGFloat, _ s: CGFloat, _ l: CGFloat) -> NSColor {
      let c = (1 - abs(2 * l - 1)) * s, x = c * (1 - abs((h / 60).truncatingRemainder(dividingBy: 2) - 1)), m = l - c / 2
      let (r, g, b): (CGFloat, CGFloat, CGFloat) = h < 60 ? (c, x, 0) : h < 120 ? (x, c, 0) : h < 180 ? (0, c, x) : h < 240 ? (0, x, c) : h < 300 ? (x, 0, c) : (c, 0, x)
      return NSColor(srgbRed: r + m, green: g + m, blue: b + m, alpha: 1)
    }
    func pair(_ day: NSColor, _ night: NSColor) -> NSColor { NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? night : day } }
    switch type {
    case "comment", "prolog", "cdata": return pair(hsl(230, 0.04, 0.64), hsl(220, 0.10, 0.40))
    case "doctype", "punctuation", "entity": return pair(hsl(230, 0.08, 0.24), hsl(220, 0.14, 0.71))
    case "attr-name", "class-name", "boolean", "constant", "number", "atrule": return pair(hsl(35, 0.99, 0.36), hsl(29, 0.54, 0.61))
    case "keyword": return pair(hsl(301, 0.63, 0.40), hsl(286, 0.60, 0.67))
    case "property", "tag", "symbol", "deleted", "important": return pair(hsl(5, 0.74, 0.59), hsl(355, 0.65, 0.65))
    case "selector", "string", "char", "builtin", "inserted", "regex", "attr-value": return pair(hsl(119, 0.34, 0.47), hsl(95, 0.38, 0.62))
    case "variable", "operator", "function": return pair(hsl(221, 0.87, 0.60), hsl(207, 0.82, 0.66))
    case "url": return pair(hsl(198, 0.99, 0.37), hsl(187, 0.47, 0.55))
    default: return nil
    }
  }

  private func table(_ raw: String, _ width: CGFloat, _ found: ObjectMarks) -> NSImage? {
    /* each cell with the place in `raw` of every character it keeps, for ObjectMarks */
    func cells(_ line: NSString, _ at: Int) -> [(text: String, map: [Int])] {
      func space(_ i: Int) -> Bool { let c = line.character(at: i); return c == 32 || c == 9 }
      var a = 0, b = line.length
      while a < b, space(a) { a += 1 }
      while b > a, space(b - 1) { b -= 1 }
      if a < b, line.character(at: a) == 124 { a += 1 }
      if b > a, line.character(at: b - 1) == 124 { b -= 1 }
      var bounds: [(Int, Int)] = [], start = a
      for i in a..<b where line.character(at: i) == 124 { bounds.append((start, i)); start = i + 1 }
      bounds.append((start, b))
      return bounds.map { (s0, e0) in
        var s = s0, e = e0
        while s < e, space(s) { s += 1 }
        while e > s, space(e - 1) { e -= 1 }
        var units: [unichar] = [], map: [Int] = [], i = s
        while i < e {
          let c = line.character(at: i), d: unichar = i + 1 < e ? line.character(at: i + 1) : 0
          if (c == 42 || c == 95 || c == 61) && d == c { i += 2; continue }   /* ** __ == */
          if c == 96 { i += 1; continue }                                     /* ` */
          units.append(c); map.append(at + i); i += 1
        }
        return (String(utf16CodeUnits: units, count: units.count), map)
      }
    }
    var lineAt: [(NSString, Int)] = []
    let rawNS = raw as NSString
    rawNS.enumerateSubstrings(in: NSRange(location: 0, length: rawNS.length), options: [.byLines]) { line, r, _, _ in
      if let line, !line.trimmingCharacters(in: .whitespaces).isEmpty { lineAt.append((line as NSString, r.location)) }
    }
    let mapped = lineAt.map { cells($0.0, $0.1) }
    let lines = lineAt.map { $0.0 as String }
    guard lines.count >= 2 else { return nil }
    let maps = ([mapped[0]] + mapped.dropFirst(2)).map { $0.map(\.map) }
    func markedCell(_ s: NSAttributedString, _ r: Int, _ c: Int) -> NSAttributedString {
      found.marking(s, map: r < maps.count && c < maps[r].count ? maps[r][c] : [])
    }
    let rule = mapped[1].map(\.text)
    guard rule.allSatisfy({ !$0.isEmpty && $0.allSatisfy { "-: ".contains($0) } }) else { return nil }
    let align: [NSTextAlignment] = rule.map { $0.hasPrefix(":") && $0.hasSuffix(":") ? .center : $0.hasSuffix(":") ? .right : .left }
    let rows = ([mapped[0]] + mapped.dropFirst(2)).map { $0.map(\.text) }
    let cols = rows.map(\.count).max() ?? 0
    guard cols > 0 else { return nil }
    let padX = style.cellPad.width, padY = style.cellPad.height, open = style.openTables
    let words = style.tableFont ?? style.body
    let bold = NSFont.systemFont(ofSize: words.pointSize, weight: .semibold)
    let figure = try! NSRegularExpression(pattern: #"^[-+−]?[\d.,]+%?$|^[—–-]?$"#)
    let numeric = (0..<cols).map { c in
      open && rows.count > 1 && (c >= rule.count || !rule[c].contains(":")) && rows.dropFirst().allSatisfy { r in
        let t = c < r.count ? r[c] : ""
        return figure.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil
      } && rows.dropFirst().contains { c < $0.count && $0[c].contains(where: \.isNumber) }
    }
    let tabular = NSFont.monospacedDigitSystemFont(ofSize: words.pointSize, weight: .regular)
    func text(_ r: Int, _ c: Int) -> NSAttributedString {
      let p = NSMutableParagraphStyle(); p.alignment = numeric[c] ? .right : c < align.count ? align[c] : .left
      return NSAttributedString(string: c < rows[r].count ? rows[r][c] : "", attributes: [.font: r == 0 ? bold : numeric[c] ? tabular : words, .foregroundColor: style.ink, .paragraphStyle: p])
    }
    func side(_ c: Int) -> (CGFloat, CGFloat) { open ? (c == 0 ? 0 : padX, c == cols - 1 ? 0 : padX) : (padX, padX) }
    var widths = (0..<cols).map { c in (0..<rows.count).map { ceil(text($0, c).size().width) }.max()! + side(c).0 + side(c).1 }
    let natural = widths.reduce(0, +)
    if natural > width {
      let least: [CGFloat] = (0..<cols).map { c in
        let widest: [CGFloat] = (0..<rows.count).map { r in
          let face: NSFont = r == 0 ? bold : numeric[c] ? tabular : words
          let parts = (c < rows[r].count ? rows[r][c] : "").split(separator: " ")
          let each: [CGFloat] = parts.map { ceil(NSAttributedString(string: String($0), attributes: [.font: face]).size().width) }
          return each.max() ?? 0
        }
        return (widest.max() ?? 0) + side(c).0 + side(c).1
      }
      let floor = least.reduce(0, +)
      if floor >= width { widths = least.map { ($0 / floor * width).rounded(.down) } }
      else {
        let slack = zip(widths, least).map { max(0, $0 - $1) }, total = slack.reduce(0, +), cut = natural - width
        widths = widths.indices.map { (widths[$0] - (total > 0 ? slack[$0] / total * cut : 0)).rounded(.down) }
      }
    }
    else if open, let wide = widths.indices.max(by: { numeric[$0] == numeric[$1] ? widths[$0] < widths[$1] : numeric[$0] }) {
      widths[wide] += width - natural
    }
    let heights = rows.indices.map { r in (0..<cols).map { c in ceil(text(r, c).boundingRect(with: NSSize(width: widths[c] - side(c).0 - side(c).1, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height) }.max()! + padY * 2 }
    let size = NSSize(width: min(width, widths.reduce(0, +)), height: heights.reduce(0, +))
    found.rect = { r in
      for (i, row) in maps.enumerated() {
        for (c, map) in row.enumerated() where map.contains(where: { NSLocationInRange($0, r) || $0 == r.location }) {
          let x = widths[0..<c].reduce(0, +), y = heights[0..<i].reduce(0, +)
          return NSRect(x: x, y: y, width: widths[c], height: heights[i])
        }
      }
      return nil
    }
    let ground = style.ground
    if open {
      return NSImage(size: size, flipped: true) { r in
        var y: CGFloat = 0
        for (i, h) in heights.enumerated() {
          var x: CGFloat = 0
          for c in 0..<cols {
            let (a, b) = side(c)
            markedCell(text(i, c), i, c).draw(with: NSRect(x: x + a, y: y + padY, width: widths[c] - a - b, height: h - padY * 2), options: [.usesLineFragmentOrigin])
            x += widths[c]
          }
          y += h
          if i == 0 { NSColor.tertiaryLabelColor.setFill(); NSRect(x: 0, y: y - 1, width: r.width, height: 1).fill() }
          else if i < heights.count - 1 { NSColor.separatorColor.setFill(); NSRect(x: 0, y: y - 0.5, width: r.width, height: 0.5).fill() }
        }
        return true
      }
    }
    return NSImage(size: size, flipped: true) { r in
      let frame = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: max(0, self.style.radius - 2), yRadius: max(0, self.style.radius - 2))
      NSGraphicsContext.saveGraphicsState(); frame.addClip()
      ground.setFill(); NSRect(x: 0, y: 0, width: r.width, height: heights[0]).fill()
      NSColor.separatorColor.setFill()
      var y: CGFloat = 0
      for (i, h) in heights.enumerated() {
        var x: CGFloat = 0
        for c in 0..<cols {
          markedCell(text(i, c), i, c).draw(with: NSRect(x: x + padX, y: y + padY, width: widths[c] - padX * 2, height: h - padY * 2), options: [.usesLineFragmentOrigin])
          x += widths[c]
          if c < cols - 1, self.style.columnRules { NSRect(x: x - 0.5, y: y, width: 1, height: h).fill() }
        }
        y += h
        if i < heights.count - 1 { NSRect(x: 0, y: y - 0.5, width: r.width, height: self.style.columnRules ? 1 : 0.5).fill() }
      }
      NSGraphicsContext.restoreGraphicsState()
      NSColor.separatorColor.setStroke(); frame.lineWidth = self.style.columnRules ? 1 : 0.5; frame.stroke()
      return true
    }
  }

  /* a picture on the web is not fetched: no network */
  private func picture(_ src: String?, _ width: CGFloat) -> NSImage? {
    guard let src, !src.isEmpty, !src.contains("://") else { return nil }
    let path = src.removingPercentEncoding ?? src
    let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : base.map { $0.appendingPathComponent(path) }
    guard let url else { return nil }
    let scale = window?.backingScaleFactor ?? 2
    let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, key = "\(url.path)|\(width)|\(scale)|\(style.pictureRadius)"
    if let kept = pictures[key], kept.date == date { return kept.image }
    guard let image = NSImage(contentsOf: url), image.size.width > 0, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
    let k = min(1, width / image.size.width)
    let size = NSSize(width: (image.size.width * k).rounded(), height: (image.size.height * k).rounded())
    func context(_ space: CGColorSpace) -> CGContext? {
      CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
    /* in the picture's own space (a screenshot's Display P3) when a context of 8 bits takes it */
    guard let c = cg.colorSpace.flatMap({ $0.model == .rgb ? context($0) : nil }) ?? context(CGColorSpace(name: CGColorSpace.sRGB)!) else { return nil }
    c.interpolationQuality = .high
    let all = CGRect(x: 0, y: 0, width: c.width, height: c.height), corner = min(style.pictureRadius * scale, all.width / 2, all.height / 2)   /* CGPath refuses a corner past half a side */
    if corner > 0 { c.addPath(CGPath(roundedRect: all, cornerWidth: corner, cornerHeight: corner, transform: nil)); c.clip() }
    c.draw(cg, in: all)
    guard let made = c.makeImage() else { return nil }
    let shown = NSImage(cgImage: made, size: size)
    if pictures.count > 200 { pictures.removeAll() }
    pictures[key] = (date, shown)
    return shown
  }
  /* made once at the size shown: a picture in a paragraph is made again with each keystroke in it, and one drawn from
     its file's own size is scaled again at every draw (15 ms a keystroke on a note of screenshots, against 0.6) */
  private var pictures: [String: (date: Date?, image: NSImage)] = [:]


  /* ---------- drawn: the grounds under the text, the widgets and the rules over it ---------- */

  /* a listing's source one block, not a stripe a line */
  private func runs(_ lines: [NSRange]) -> [NSRange] {
    var out: [NSRange] = []
    for r in lines.sorted(by: { $0.location < $1.location }) {
      if let last = out.last, NSMaxRange(last) >= r.location { out[out.count - 1] = NSUnionRange(last, r) } else { out.append(r) }
    }
    return out
  }

  /* with a line's room either side: a ground's corners and a quote's bar lie a little above and below their lines */
  private func shown(in rect: NSRect) -> NSRange {
    let o = textContainerOrigin, r = rect.offsetBy(dx: -o.x, dy: -o.y).insetBy(dx: 0, dy: -24)
    if let tlm = textLayoutManager {
      let length = (string as NSString).length
      func at(_ y: CGFloat, _ end: Bool) -> Int {
        guard let f = tlm.textLayoutFragment(for: CGPoint(x: 0, y: y)) else { return y <= 0 ? 0 : length }
        return textOffset(end ? f.rangeInElement.endLocation : f.rangeInElement.location)
      }
      let a = at(max(0, r.minY), false), b = max(a, at(r.maxY, true))
      return NSRange(location: a, length: b - a)
    }
    guard let lm = layoutManager, let tc = textContainer else { return NSRange(location: 0, length: 0) }
    let g = lm.glyphRange(forBoundingRect: NSRect(x: 0, y: r.minY, width: tc.size.width, height: r.height), in: tc)
    return lm.characterRange(forGlyphRange: g, actualGlyphRange: nil)
  }

  /* ---------- places, on either TextKit, in the text container's coordinates ---------- */

  /// The box as TextKit 1 gives it: the container's width, the line and the room under it to the next. TextKit 2 sets a
  /// paragraph's line spacing above each line rather than under it: its box is the line's text and that spacing.
  private func place(of c: Int) -> (box: NSRect, x: CGFloat, baseline: CGFloat)? {
    let width = textContainer?.size.width ?? bounds.width
    if let tlm = textLayoutManager {
      guard let loc = textRange(NSRange(location: c, length: 0))?.location, let f = tlm.textLayoutFragment(for: loc) else { return nil }
      let i = c - textOffset(f.rangeInElement.location), frame = f.layoutFragmentFrame
      guard let line = f.textLineFragments.first(where: { NSLocationInRange(i, $0.characterRange) }) ?? f.textLineFragments.last else { return nil }
      let tb = line.typographicBounds, top = frame.minY + tb.minY
      let spacing = (f.textElement as? NSTextParagraph)?.attributedString.attribute(.paragraphStyle, at: 0, effectiveRange: nil).flatMap { ($0 as? NSParagraphStyle)?.lineSpacing } ?? style.lineSpacing
      return (NSRect(x: 0, y: top, width: width, height: tb.height + spacing), frame.minX + tb.minX + line.locationForCharacter(at: i).x, top + line.glyphOrigin.y)
    }
    guard let lm = layoutManager else { return nil }
    let g = lm.glyphIndexForCharacter(at: c)
    guard g < lm.numberOfGlyphs else { return nil }
    let line = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil), at = lm.location(forGlyphAt: g)
    return (line, line.minX + at.x, line.minY + at.y)
  }
  private func box(of r: NSRange) -> NSRect? {
    if textLayoutManager != nil {
      guard let first = place(of: r.location), let last = place(of: max(r.location, NSMaxRange(r) - 1)) else { return nil }
      return NSRect(x: 0, y: first.box.minY, width: first.box.width, height: last.box.maxY - first.box.minY)
    }
    guard let lm = layoutManager, let tc = textContainer else { return nil }
    return lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: r, actualCharacterRange: nil), in: tc)
  }
  private func meets(_ r: NSRange, _ part: NSRange) -> Bool { r.location <= NSMaxRange(part) && NSMaxRange(r) >= part.location }

  open override func drawBackground(in rect: NSRect) {
    super.drawBackground(in: rect)
    guard isLive, let tc = textContainer else { return }
    let o = textContainerOrigin, part = shown(in: rect)
    style.quoteBar.setFill()
    for r in quotes where meets(r, part) {
      guard let box = box(of: r) else { continue }
      NSBezierPath(roundedRect: NSRect(x: o.x + tc.lineFragmentPadding, y: o.y + box.minY, width: 3, height: box.height - style.lineSpacing), xRadius: 1.5, yRadius: 1.5).fill()
    }
    style.ground.setFill()
    for r in runs(grounds) where meets(r, part) {
      guard let box = box(of: r) else { continue }
      NSBezierPath(roundedRect: NSRect(x: o.x - 4, y: o.y + box.minY - 2, width: tc.size.width + 8 - tc.lineFragmentPadding * 2, height: box.height + 4), xRadius: 6, yRadius: 6).fill()
    }
  }

  public override func draw(_ dirty: NSRect) {
    super.draw(dirty)
    guard isLive, let tc = textContainer else { return }
    let o = textContainerOrigin, part = shown(in: dirty)
    for (c, d) in widgets where NSLocationInRange(c, part) || c == NSMaxRange(part) {
      guard let (line, lx, lb) = place(of: c) else { continue }
      let x = o.x + lx, baseline = o.y + lb
      if let img = d.image {
        tinted(img).draw(in: NSRect(x: x + 2, y: baseline - d.size.height + d.depth, width: d.size.width, height: d.size.height))
        continue
      }
      if let parts = d.cite { drawCite(parts, d.font ?? style.body, x: x, baseline: baseline); continue }
      let w = d.widget, mid = o.y + line.minY + (line.height - style.lineSpacing) / 2
      switch w.mark {
      case "task":
        let side: CGFloat = style.roundTasks ? (style.body.pointSize * 1.15).rounded() : 13
        let box = NSRect(x: x + 1, y: mid - side / 2, width: side, height: side)
        let path = style.roundTasks ? NSBezierPath(ovalIn: box.insetBy(dx: 0.75, dy: 0.75)) : NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3)
        if w.done == true {
          NSColor.controlAccentColor.setFill(); (style.roundTasks ? NSBezierPath(ovalIn: box) : path).fill()
          let tick = NSBezierPath(); tick.lineWidth = style.roundTasks ? 1.8 : 1.6; tick.lineCapStyle = .round; tick.lineJoinStyle = .round
          tick.move(to: NSPoint(x: box.minX + 3, y: box.midY)); tick.line(to: NSPoint(x: box.minX + 5.5, y: box.maxY - 3.5)); tick.line(to: NSPoint(x: box.maxX - 3, y: box.minY + 3.5))
          NSColor.white.setStroke(); tick.stroke()
        } else { (style.roundTasks ? style.bullet : style.faint).setStroke(); path.lineWidth = style.roundTasks ? 1.5 : 1.2; path.stroke() }
      case "number":
        let s = NSAttributedString(string: "\(w.n ?? 1).", attributes: [.font: style.body, .foregroundColor: style.faint])
        s.draw(at: NSPoint(x: x + d.size.width - 5 - s.size().width, y: baseline - style.body.ascender))
      default:
        style.bullet.setFill(); NSBezierPath(ovalIn: NSRect(x: x + 3, y: mid - 2.5, width: 5, height: 5)).fill()
      }
    }
    let here = Set(blocks.map { $0.range.location })
    shownBlocks = shownBlocks.filter { here.contains($0.key) }
    for b in blocks where meets(b.range, part) {
      guard let line = place(of: b.range.location)?.box else { continue }
      let s = b.image.size
      let x = b.centred ? o.x + (tc.size.width - s.width) / 2 : o.x + tc.lineFragmentPadding
      let rect = NSRect(x: x, y: o.y + line.minY + 4, width: s.width, height: s.height)
      tinted(b.image).draw(in: rect)
      if let f = b.found, f.whole, f.holds {
        let column = NSRect(x: o.x + tc.lineFragmentPadding, y: rect.minY - 6, width: tc.size.width - 2 * tc.lineFragmentPadding, height: rect.height + 12)
        let ring = NSBezierPath(roundedRect: column.insetBy(dx: 1, dy: 1), xRadius: style.radius, yRadius: style.radius)
        ring.lineWidth = 2; NSColor.findHighlightColor.setStroke(); ring.stroke()
      }
      guard codes[b.range.location] != nil else { continue }
      shownBlocks[b.range.location] = rect
      if hovered == b.range.location || copied == b.range.location {
        let symbol = NSImage(systemSymbolName: copied == b.range.location ? "checkmark" : "doc.on.doc", accessibilityDescription: String(localized: "Copy"))?
          .withSymbolConfiguration(.init(pointSize: 12, weight: .regular))
        if let symbol {
          let box = copyRect(rect), s = symbol.size
          NSImage(size: s, flipped: false) { r in symbol.draw(in: r); NSColor.secondaryLabelColor.set(); r.fill(using: .sourceAtop); return true }
            .draw(in: NSRect(x: box.midX - s.width / 2, y: box.midY - s.height / 2, width: s.width, height: s.height))
        }
      }
    }
    for r in rules where meets(r, part) {
      guard let line = place(of: r.location)?.box else { continue }
      NSColor.separatorColor.setFill()
      NSRect(x: o.x, y: o.y + line.midY, width: tc.size.width - tc.lineFragmentPadding * 2, height: 1).fill()
    }
  }

  private static let citeGap: CGFloat = 3
  private var citeSymbols: [CGFloat: NSImage] = [:]
  private func citeSymbol(_ font: NSFont) -> NSImage? {
    if let s = citeSymbols[font.pointSize] { return s }
    let s = NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: font.pointSize, weight: .regular, scale: .small))
    citeSymbols[font.pointSize] = s
    return s
  }
  private func citeWidth(_ parts: [(label: String, known: Bool)], _ font: NSFont) -> CGFloat {
    let gap = ("; " as NSString).size(withAttributes: [.font: font]).width, symbol = citeSymbol(font)?.size.width ?? 0
    return parts.enumerated().reduce(0) { w, p in
      w + (p.offset > 0 ? gap : 0) + (p.element.known ? symbol + Self.citeGap : 0) + (p.element.label as NSString).size(withAttributes: [.font: font]).width
    }
  }
  private func drawCite(_ parts: [(label: String, known: Bool)], _ font: NSFont, x: CGFloat, baseline: CGFloat) {
    var at = x
    for (i, p) in parts.enumerated() {
      if i > 0 {
        let gap = NSAttributedString(string: "; ", attributes: [.font: font, .foregroundColor: style.ink])
        gap.draw(at: NSPoint(x: at, y: baseline - font.ascender)); at += gap.size().width
      }
      if p.known, let symbol = citeSymbol(font) {
        let s = symbol.size, ink = style.link
        NSImage(size: s, flipped: false) { r in symbol.draw(in: r); ink.set(); r.fill(using: .sourceAtop); return true }
          .draw(in: NSRect(x: at, y: baseline + 2 - s.height, width: s.width, height: s.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        at += s.width + Self.citeGap
      }
      let label = NSAttributedString(string: p.label, attributes: [.font: font, .foregroundColor: p.known ? style.link : style.faint])
      label.draw(at: NSPoint(x: at, y: baseline - font.ascender)); at += label.size().width
    }
  }

  /* a match in a table or a listing is where the picture draws it, not at the object's folded lines */
  package override func paintsMark(_ r: NSRange) -> Bool { !isLive || !blocks.contains { NSIntersectionRange($0.range, r).length > 0 } }

  package override func revealBox(_ range: NSRange) -> NSRect {
    if isLive, let b = blocks.first(where: { NSLocationInRange(range.location, $0.range) }), let f = b.found, let offset = f.offset,
       let line = place(of: b.range.location)?.box, let tc = textContainer,
       let inside = f.rect?(NSRange(location: range.location - b.range.location - offset, length: range.length)) {
      let o = textContainerOrigin, s = b.image.size
      let x = b.centred ? o.x + (tc.size.width - s.width) / 2 : o.x + tc.lineFragmentPadding
      return inside.offsetBy(dx: x, dy: o.y + line.minY + 4)
    }
    return super.revealBox(range)
  }

  package override func didMark() {
    var changed = false
    let now = markedPlace
    for b in blocks {
      if let f = b.found, f.whole {
        let holds = !marks(in: b.range).isEmpty
        if holds != f.holds { f.holds = holds; changed = true }
        continue
      }
      guard let f = b.found, let offset = f.offset else { continue }
      let base = b.range.location + offset
      let inside = marks(in: b.range).map { NSRange(location: $0.location - base, length: $0.length) }
      let current = now.flatMap { NSIntersectionRange($0, b.range).length > 0 ? NSRange(location: $0.location - base, length: $0.length) : nil }
      if inside != f.marks || current != f.current { f.marks = inside; f.current = current; changed = true }
    }
    if changed { setNeedsDisplay(visibleRect) }
  }

  private func tinted(_ image: NSImage) -> NSImage {
    guard image.isTemplate else { return image }
    let ink = style.ink
    return NSImage(size: image.size, flipped: false) { r in image.draw(in: r); ink.set(); r.fill(using: .sourceAtop); return true }
  }

  /* ---------- the writing helpers (Writing.swift) ---------- while typing, a change is made as typing makes one, one
     undo step with the rest of the insert; else one undo step of its own */
  open override func keyDown(with event: NSEvent) {
    if writingKey(event) { return }
    super.keyDown(with: event)
  }
  open override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if window?.firstResponder === self, event.type == .keyDown, writingKey(event) { return true }
    return super.performKeyEquivalent(with: event)
  }
  private func writingKey(_ event: NSEvent) -> Bool {
    guard !hasMarkedText(), pendingKeys.isEmpty else { return false }
    let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
    let typing = editor == nil || mode == .insert, ns = string as NSString
    let ranges = selectedRanges.map(\.rangeValue)
    if flags.subtracting(.shift) == .command {
      let k = event.charactersIgnoringModifiers?.lowercased() ?? ""
      let kind: Writing.Kind? = flags.contains(.shift) ? (k == "h" ? .highlight : nil) : k == "b" ? .bold : k == "i" ? .italic : nil
      guard let kind else { return false }
      if typing || mode.isVisual { apply(Writing.emphasize(ns, ranges, kind), typing: typing) }
      else if mode == .normal, ranges.allSatisfy({ Writing.word(ns, at: $0.location) != nil }) { apply(Writing.emphasize(ns, ranges, kind, word: true), typing: false) }
      return true
    }
    guard typing, flags.subtracting(.shift).isEmpty, let typed = event.characters, !typed.isEmpty else { return false }
    let key = event.keyCode == 36 || event.keyCode == 76 ? "\r" : event.keyCode == 48 ? "\t" : event.keyCode == 51 ? "\u{7f}" : typed
    guard ["\r", "\t", "\u{7f}", "*", "_", "`", "=", "$", "~", "[", "(", "{", ")", "]", "}"].contains(key) else { return false }
    return apply(Writing.key(ns, ranges, key: key, shift: flags.contains(.shift)), typing: true)
  }
  @discardableResult private func apply(_ outcome: Writing.Outcome, typing: Bool) -> Bool {
    switch outcome {
    case .pass: return false
    case .spent: return true
    case .change(let c):
      if let r = c.range {
        if typing { insertText(c.text, replacementRange: r) } else { replaceExternally(r, with: c.text) }
      }
      setSelectedRanges(c.selection.map { NSValue(range: $0) }, affinity: .downstream, stillSelecting: false)
      scrollRangeToVisible(selectedRange())
      return true
    }
  }

  /* ---------- a picture pasted or dropped (Pictures.swift) ---------- */
  public override func paste(_ sender: Any?) {
    if insertPictures(from: Self.pasteboard, at: nil) { return }
    super.paste(sender)
  }
  /* a plain text view enables Paste only for a type it reads itself, which a picture's data (a screenshot) is not */
  public override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
    if item.action == #selector(paste(_:)), isEditable, keepPicture != nil, !Pictures.read(Self.pasteboard).isEmpty { return true }
    return super.validateUserInterfaceItem(item)
  }
  private func dropsPictures(_ s: NSDraggingInfo) -> Bool { keepPicture != nil && !Pictures.read(s.draggingPasteboard).isEmpty }
  public override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { dropsPictures(s) ? .copy : super.draggingEntered(s) }
  public override func draggingUpdated(_ s: NSDraggingInfo) -> NSDragOperation {
    guard dropsPictures(s) else { return super.draggingUpdated(s) }
    let at = characterIndexForInsertion(at: convert(s.draggingLocation, from: nil))
    setSelectedRange(NSRange(location: at, length: 0))
    return .copy
  }
  public override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
    if dropsPictures(s) {
      window?.makeFirstResponder(self)
      return insertPictures(from: s.draggingPasteboard, at: characterIndexForInsertion(at: convert(s.draggingLocation, from: nil)))
    }
    return super.performDragOperation(s)
  }

  private func copyRect(_ block: NSRect) -> NSRect { NSRect(x: block.maxX - 30, y: block.minY + 20, width: 22, height: 22) }
  public override func updateTrackingAreas() {
    super.updateTrackingAreas()
    for t in trackingAreas where t.userInfo?["live"] != nil { removeTrackingArea(t) }
    addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: ["live": true]))
  }
  public override func mouseMoved(with e: NSEvent) {
    super.mouseMoved(with: e)
    let p = convert(e.locationInWindow, from: nil)
    let now = isLive ? shownBlocks.first(where: { $0.value.contains(p) })?.key : nil
    if now != hovered { hovered = now; needsDisplay = true }
    if let at = now, let b = shownBlocks[at], copyRect(b).contains(p) { NSCursor.pointingHand.set() }
  }
  public override func mouseExited(with e: NSEvent) { super.mouseExited(with: e); if hovered != nil { hovered = nil; needsDisplay = true } }

  open override func mouseDown(with e: NSEvent) {
    let p = convert(e.locationInWindow, from: nil)
    if isLive, let b = shownBlocks.first(where: { copyRect($0.value).contains(p) }).map({ (at: $0.key, rect: $0.value) }), b.at == hovered, let code = codes[b.at] {
      NSPasteboard.general.clearContents(); NSPasteboard.general.setString(code, forType: .string)
      copied = b.at; needsDisplay = true
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in if self?.copied == b.at { self?.copied = nil; self?.needsDisplay = true } }
      return
    }
    if isLive, let c = taskAt(convert(e.locationInWindow, from: nil)), tick(c) { return }
    if isLive, let open = openCite, let c = citesDrawn().first(where: { $0.rect.contains(p) }) { open(c.key, c.locator); return }
    super.mouseDown(with: e)
  }
  /* through the view, so that undo has it; false when the line is no task */
  @discardableResult private func tick(_ c: Int) -> Bool {
    let ns = string as NSString, r = ns.lineRange(for: NSRange(location: c, length: 0)), line = ns.substring(with: r)
    guard let m = line.range(of: #"^\s*(?:[-*+]|\d+[.)])\s+\[([ xX])\]"#, options: .regularExpression) else { return false }
    let box = (line as NSString).range(of: "[", options: [], range: NSRange(m, in: line))
    let at = NSRange(location: r.location + box.location + 1, length: 1), was = ns.substring(with: at)
    if shouldChangeText(in: at, replacementString: was == " " ? "x" : " ") {
      textStorage?.replaceCharacters(in: at, with: was == " " ? "x" : " ")
      didChangeText()
    }
    return true
  }
  /// In the screen's coordinates, for Click with keyboard: the accessibility tree does not hold them.
  package func taskBoxesShown() -> [(rect: NSRect, tick: () -> Void)] {
    guard isLive, let w = window else { return [] }
    let o = textContainerOrigin, shown = visibleRect
    var out: [(rect: NSRect, tick: () -> Void)] = []
    for (c, d) in widgets where d.widget.mark == "task" {
      guard let (line, x, _) = place(of: c) else { continue }
      let r = NSRect(x: o.x + x, y: o.y + line.minY, width: d.size.width, height: line.height)
      guard shown.intersects(r) else { continue }
      out.append((w.convertToScreen(convert(r, to: nil)), { [weak self] in self?.tick(c) }))
    }
    return out
  }
  /// In the screen's coordinates, for mac/CommonUI/Keys/Hints.swift.
  package func citesShown() -> [(rect: NSRect, key: String, open: () -> Void)] {
    guard isLive, let w = window, let open = openCite else { return [] }
    let shown = visibleRect
    return citesDrawn().filter { shown.intersects($0.rect) }.map { c in (w.convertToScreen(convert(c.rect, to: nil)), c.key, { open(c.key, c.locator) }) }
  }
  /* each paper of each citation drawn, its symbol and label; a key no paper has takes no click */
  private func citesDrawn() -> [(rect: NSRect, key: String, locator: String?)] {
    let o = textContainerOrigin
    var out: [(rect: NSRect, key: String, locator: String?)] = []
    for (c, d) in widgets {
      guard let parts = d.cite, let keys = d.widget.keys, keys.count == parts.count, let (line, x, _) = place(of: c) else { continue }
      let font = d.font ?? style.body, gap = ("; " as NSString).size(withAttributes: [.font: font]).width, symbol = citeSymbol(font)?.size.width ?? 0
      var at = o.x + x
      for (i, p) in parts.enumerated() {
        if i > 0 { at += gap }
        let width = (p.known ? symbol + Self.citeGap : 0) + (p.label as NSString).size(withAttributes: [.font: font]).width
        let locator = d.widget.locators.flatMap { i < $0.count && !$0[i].isEmpty ? $0[i] : nil }
        if p.known { out.append((NSRect(x: at, y: o.y + line.minY, width: width, height: line.height), keys[i], locator)) }
        at += width
      }
    }
    return out
  }
  private func taskAt(_ point: NSPoint) -> Int? {
    let o = textContainerOrigin
    for (c, d) in widgets where d.widget.mark == "task" {
      guard let (line, x, _) = place(of: c) else { continue }
      if NSRect(x: o.x + x, y: o.y + line.minY, width: d.size.width, height: line.height).contains(point) { return c }
    }
    return nil
  }
}

/* what a search found inside an object drawn in place, in the object's own text (`raw` a table's, the code a listing's) */
final class ObjectMarks {
  var marks: [NSRange] = [], current: NSRange?
  /// A formula or a picture, whose source is not what is drawn: a ring around it while it holds a match.
  let whole: Bool
  var holds = false
  /// Set as the picture is made.
  var rect: ((NSRange) -> NSRect?)?
  /// Where the object's text begins in its lines; nil when it is not found there, and nothing is marked in it.
  let offset: Int?
  init(within lines: String, _ text: String) {
    let r = text.isEmpty ? NSRange(location: 0, length: 0) : (lines as NSString).range(of: text)
    offset = r.location == NSNotFound ? nil : r.location
    whole = false
  }
  init(whole: Void) { offset = nil; self.whole = true }
  /// `map`: each character's place in the object's text (a table's cells drop its marks); nil, the text is the object's
  /// own.
  func marking(_ s: NSAttributedString, map: [Int]?) -> NSAttributedString {
    guard offset != nil, !marks.isEmpty || current != nil else { return s }
    let m = NSMutableAttributedString(attributedString: s), n = m.length
    func runs(_ r: NSRange) -> [NSRange] {
      guard let map else {
        let a = max(0, r.location), b = min(n, NSMaxRange(r))
        return b > a ? [NSRange(location: a, length: b - a)] : []
      }
      var out: [NSRange] = [], start = -1
      let k = min(n, map.count)
      for i in 0..<k {
        let inside = NSLocationInRange(map[i], r)
        if inside, start < 0 { start = i } else if !inside, start >= 0 { out.append(NSRange(location: start, length: i - start)); start = -1 }
      }
      if start >= 0 { out.append(NSRange(location: start, length: k - start)) }
      return out
    }
    for r in marks { for x in runs(r) { m.addAttribute(.backgroundColor, value: VimTextView.found, range: x) } }
    if let c = current { for x in runs(c) { m.addAttributes([.backgroundColor: NSColor.findHighlightColor, .foregroundColor: NSColor(white: 0.11, alpha: 1)], range: x) } }
    return m
  }
}
