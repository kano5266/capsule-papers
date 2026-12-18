/* vim's footer, in the system's clear glass over the text's foot. It knows vim alone: what is an app's own the app
   names and colours through `own` and `badge`. vim's line (VimBar) is kept unseen, still hearing vim and owning the
   command line's field; this draws what it says. The: and / line at the top floats as Neovim's floating command line.
   Footer.mono = { Mono.font($0, $1) } an app's own monospaced face, set at launch footer.own = "DECK"; footer.owning =
   true the app's own mode in vim's place, while the keys are the app's footer.badge = ("ARRANGE", aqua) a chip of the
   app's after the mode footer.showsPosition = true where the caret is, for a text with no gutter (a note written live) */
import AppKit
import SwiftUI

package final class Footer: NSView {
  /// The footer's monospaced face; an app with one of its own sets it at launch.
  package static var mono: (CGFloat, NSFont.Weight) -> NSFont = { .monospacedSystemFont(ofSize: $0, weight: $1) }
  package enum Place: String { case bottom, top }   /* where the : and / line opens */
  package let bar: VimBar
  package var place: Place = .bottom { didSet { if place != oldValue { seat(); update(animated: false) } } }
  package var own = "" { didSet { if own != oldValue { update() } } }
  package var owning = false { didSet { if owning != oldValue { update() } } }
  package var badge: (word: String, ground: NSColor)? { didSet { if badge?.word != oldValue?.word || badge?.ground != oldValue?.ground { update() } } }
  package var finding: TextFind? {
    didSet {
      guard finding !== oldValue else { return }
      if let f = oldValue { for v in f.footerViews { v.removeFromSuperview() } }
      if let f = finding { for v in f.footerViews { v.translatesAutoresizingMaskIntoConstraints = true; clip.addSubview(v) } }
      update()
    }
  }

  private let glass = FooterGlass()
  private lazy var host: NSHostingView<FooterGlassView> = {
    let h = NSHostingView(rootView: FooterGlassView(glass: glass))
    h.sizingOptions = []          /* no constraints of its own: the footer's size is the app's */
    h.safeAreaRegions = []        /* the footer's corner its own, not moved by the window's bars */
    return h
  }()
  /* the capsule's row, laid out by hand (update), never by Auto Layout, whose layout the glass's motion takes with it.
     Not flipped: the row stands on its foot, where the capsule's foot stays as it grows */
  private let clip = NSView(), lineRow = NSStackView(), wordBox = NSView()
  private var shownInRow: [ObjectIdentifier: NSRect] = [:]
  private let modeChip = Chip(), badgeChip = Chip()
  private let keysLabel = Footer.label(), wordLabel = Footer.label(), wordAlone = Footer.label(), prefixLabel = Footer.label()
  private var laid: NSSize = .zero

  /* as vim's ruler: the column counts the hidden markup, as vim counts, so that it agrees with :8 and | */
  package var showsPosition = false {
    didSet {
      guard showsPosition != oldValue else { return }
      wordLabel.maximumNumberOfLines = showsPosition ? 1 : 4
      wordLabel.lineBreakMode = showsPosition ? .byTruncatingTail : .byWordWrapping
      follow(); position()
    }
  }
  private let placeLabel = Footer.label(), placeBox = NSView()
  private var placeText = "", following = false

  /* 4 puts a row of 28 concentric with a card's corner of 18 (4 + 14) */
  package var inset: CGFloat = 4 { didSet { if inset != oldValue { update(animated: false) } } }
  private var size: CGFloat = 18, line: CGFloat = 28   /* SourceView's: the size, a line 1.55 of it */
  private var rowEdge: CGFloat = 4
  private var rowGap: CGFloat = 8, lineGap: CGFloat = 7   /* between the row's views; after the line's prefix */
  /* the room the text keeps below its last line, so that it scrolls above the glass */
  package var room: CGFloat { inset + line + 8 }

  package init(bar: VimBar) {
    self.bar = bar
    super.init(frame: .zero)
    host.frame = bounds; host.autoresizingMask = [.width, .height]
    addSubview(host)
    for l in [wordLabel, wordAlone] { l.maximumNumberOfLines = 4; l.lineBreakMode = .byWordWrapping }
    keysLabel.textColor = .secondaryLabelColor
    prefixLabel.textColor = .secondaryLabelColor
    lineRow.orientation = .horizontal; lineRow.alignment = .centerY
    clip.wantsLayer = true
    for v in [modeChip, badgeChip, keysLabel, wordLabel] { clip.addSubview(v) }
    bar.field.removeFromSuperview()
    /* under the row's own hugging (250): tied, Auto Layout chose either, at times a field as wide as its text, which
       scrolled it at each key */
    bar.field.setContentHuggingPriority(.init(1), for: .horizontal)
    seat()
    type(size, line: line)
    wordBox.addSubview(wordAlone)
    placeBox.addSubview(placeLabel)
    placeLabel.textColor = .labelColor   /* information read, not a hint */
    bar.onChange = { [weak self] in self?.update() }
    for g in [clip, wordBox] { g.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(clicked))) }
  }
  package required init?(coder: NSCoder) { fatalError() }

  package override var isFlipped: Bool { true }
  /* the hosting view over the whole footer would take every click from the text under it */
  package override func hitTest(_ point: NSPoint) -> NSView? {
    let p = convert(point, from: superview)
    guard glass.on, glass.pieces.contains(where: { $0.frame.contains(p) }) else { return nil }
    let v = super.hitTest(point)
    return v === self || v === host ? nil : v
  }
  /* for the self-test */
  package private(set) var capsuleFrame: NSRect = .zero
  package var modeFrame: NSRect { modeChip.convert(modeChip.bounds, to: self) }
  package var onWordClick: (() -> Void)?
  @objc private func clicked() { if !bar.isPromptOpen { onWordClick?() } }
  /* so that a second press answered as the first was is seen */
  package func blinkWord() {
    for l in [wordLabel, wordAlone] { l.alphaValue = 0 }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { [weak self] in
      guard let self else { return }
      for l in [self.wordLabel, self.wordAlone] { l.alphaValue = 1 }
    }
  }
  /* SwiftUI's.materialize, as the system's glass comes and goes: AppKit's glass has no transition of its own (the macOS
     27 SDK) */
  package var isShown: Bool { glass.on }
  package func show(_ on: Bool, animated: Bool = true) {
    guard on != glass.on else { return }
    if on { update(animated: false) }
    let motion: Animation? = !animated || window == nil ? nil : Frame.glassMotion(on).speed(1 / Self.slow)
    var t = Transaction(animation: motion)
    t.disablesAnimations = motion == nil
    withTransaction(t) { glass.on = on }
  }
  private static var curve: Animation { Frame.glassMotion(true).speed(1 / slow) }
  /* for a trial copy */
  private var findLook = false
  package override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    guard window != nil, !findLook, ProcessInfo.processInfo.environment["CAPSULE_FOOTER_FIND"] == "1" else { return }
    findLook = true
    func cycle() {
      guard let v = bar.textView as? AnchoredTextView else { return }
      let f = TextFind.of(v); f.footer = self
      f.open()
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5 * Self.slow) { NSLog("footer find open: %@", NSStringFromRect(self.capsuleFrame)) }
      DispatchQueue.main.asyncAfter(deadline: .now() + 3 * Self.slow) {
        f.shut()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5 * Self.slow) { NSLog("footer find shut: %@", NSStringFromRect(self.capsuleFrame)) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3 * Self.slow) { cycle() }
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 4) { cycle() }
  }
  private static let slow: Double = ProcessInfo.processInfo.environment["CAPSULE_FOOTER_SLOW"].flatMap { Double($0) } ?? 1

  /* laid out again only for a new size: a layout asked while the capsule moves would cut its motion short */
  package override func layout() {
    super.layout()
    if bounds.size != laid { laid = bounds.size; update(animated: false) }
  }

  private func seat() {
    for v in [prefixLabel, bar.field] {
      if place == .bottom, v.superview !== clip {
        (v.superview as? NSStackView)?.removeArrangedSubview(v); v.removeFromSuperview()
        v.translatesAutoresizingMaskIntoConstraints = true; clip.addSubview(v)
      } else if place == .top, v.superview !== lineRow {
        v.removeFromSuperview(); lineRow.addArrangedSubview(v)
      }
    }
  }

  package func type(_ size: CGFloat, line: CGFloat) {
    self.size = size; self.line = line
    let small = (size * 0.72).rounded(), font = Self.mono(small, .regular), bold = Self.mono(small, .semibold)
    for l in [keysLabel, wordLabel, wordAlone, placeLabel] { l.font = font }
    prefixLabel.font = bold
    bar.field.font = font
    for c in [modeChip, badgeChip] { c.type(bold, height: (size * 1.1).rounded()) }   /* a page badge's height */
    let pad = (small * 0.6).rounded()
    let edge = ((line - (size * 1.1).rounded()) / 2).rounded()   /* the chip as far from the capsule's ends as from its top */
    rowGap = pad; rowEdge = edge; lineGap = (size * 0.4).rounded()
    lineRow.spacing = (size * 0.4).rounded(); lineRow.edgeInsets = NSEdgeInsets(top: 0, left: pad + 4, bottom: 0, right: pad + 4)
    update(animated: false)
  }

  /* what the face lacks (JetBrains Mono has no ● nor ✓) drawn from the system's monospaced face: the font macOS would
     pick has a taller line, which stood the capsule higher around the word */
  private static let measure = NSLayoutManager()
  private static func held(_ word: String, _ label: NSTextField, _ color: NSColor) -> NSAttributedString {
    let face = label.font ?? .systemFont(ofSize: NSFont.systemFontSize), h = measure.defaultLineHeight(for: face)
    let p = NSMutableParagraphStyle(); p.minimumLineHeight = h; p.maximumLineHeight = h; p.lineBreakMode = label.lineBreakMode
    let s = NSMutableAttributedString(string: word, attributes: [.font: face, .foregroundColor: color, .paragraphStyle: p])
    let ns = word as NSString, system = NSFont.monospacedSystemFont(ofSize: face.pointSize, weight: face.fontDescriptor.symbolicTraits.contains(.bold) ? .semibold : .regular)
    var i = 0
    while i < ns.length {
      let r = ns.rangeOfComposedCharacterSequence(at: i)
      var u = Array(ns.substring(with: r).utf16), g = [CGGlyph](repeating: 0, count: u.count)
      if !CTFontGetGlyphsForCharacters(face, &u, &g, u.count) { s.addAttribute(.font, value: system, range: r) }
      i = NSMaxRange(r)
    }
    return s
  }

  private static func label() -> NSTextField {
    let l = NSTextField(labelWithString: ""); l.lineBreakMode = .byTruncatingTail; return l
  }

  /* ---------- what is shown, and where ---------- */
  package func update(animated: Bool = true) {
    let open = bar.isPromptOpen, mode = bar.mode.lowercased()
    let word = bar.message.isEmpty ? bar.note : bar.message
    let color: NSColor = bar.message.isEmpty ? bar.noteColor : .labelColor
    let finds = finding != nil && !open
    let owned = owning && !own.isEmpty && !finds
    modeChip.isHidden = mode.isEmpty && !owned && !finds
    let holdsLine = open && place == .bottom
    if !mode.isEmpty {
      let (ground, ink): (NSColor, NSColor) =
        mode.hasPrefix("insert") || mode.hasPrefix("replace") ? (.controlAccentColor, .white)
        : mode.hasPrefix("visual") ? (AppColour.blue.toneNS, .white)
        : (.quaternaryLabelColor, .labelColor)
      modeChip.set(mode.uppercased(), ground, ink)
    }
    if owned { modeChip.set(own, .labelColor, .textBackgroundColor) }
    if finds { modeChip.set("FIND", .quaternaryLabelColor, .labelColor) }   /* quiet: the field is what is seen */
    if let badge { badgeChip.set(badge.word, badge.ground, .white) }
    badgeChip.isHidden = badge == nil || finds
    keysLabel.stringValue = bar.keys
    prefixLabel.stringValue = bar.prefix
    let alone = place == .top   /* the word a capsule of its own */
    keysLabel.isHidden = bar.keys.isEmpty || holdsLine || finds
    wordLabel.attributedStringValue = Self.held(word, wordLabel, color); wordLabel.isHidden = word.isEmpty || alone || holdsLine || finds
    if let f = finding { for v in f.footerViews { v.isHidden = !finds } }
    wordAlone.attributedStringValue = Self.held(word, wordAlone, color)
    prefixLabel.isHidden = !open   /* the field's own is vim's line's */
    let W = bounds.width, H = bounds.height, i = inset, h = line
    guard W > 0, H > 0 else { return }
    let something = !mode.isEmpty || owned || finds || badge != nil || !bar.keys.isEmpty || (!word.isEmpty && !alone)
    let placed = showsPosition && !placeText.isEmpty && !holdsLine
    let ppad = ((size * 0.72).rounded() * 0.6 + 4).rounded()
    let pw = placeLabel.fittingSize.width + 2 * ppad
    let px = W - i - pw - (alone && !word.isEmpty ? min(W * 0.6, wordAlone.fittingSize.width + 2 * (size * 0.7).rounded()) + 6 : 0)
    let most = placed ? max(h, px - 6 - i) : W - 2 * i

    let edge = rowEdge
    var row: [(view: NSView, size: NSSize, gap: CGFloat)] = []
    if !modeChip.isHidden { row.append((modeChip, modeChip.intrinsicContentSize, rowGap)) }
    if !badgeChip.isHidden { row.append((badgeChip, badgeChip.intrinsicContentSize, rowGap)) }
    if finds, let f = finding {
      /* the field and the buttons no taller than the mode's chip, so that the capsule keeps the row's height */
      let tall = modeChip.intrinsicContentSize.height
      let button = NSSize(width: 22, height: min(20, tall)), counted = f.count.stringValue.isEmpty ? NSSize.zero : f.count.fittingSize
      f.count.isHidden = counted.width == 0
      let after = (counted.width > 0 ? counted.width + rowGap : 0) + 3 * button.width + 4
      let before = row.reduce(2 * edge) { $0 + $1.size.width + $1.gap }
      let typed = ceil((f.field.stringValue as NSString).size(withAttributes: [.font: f.field.font ?? NSFont.systemFont(ofSize: 13)]).width) + 12
      let fw = max(60, min(max(150, typed), most - before - after - rowGap))
      row.append((f.field, NSSize(width: fw, height: min(f.field.fittingSize.height, tall)), rowGap))
      if counted.width > 0 { row.append((f.count, counted, rowGap)) }
      row.append((f.previous, button, 2)); row.append((f.next, button, 2)); row.append((f.close, button, 0))
    } else if holdsLine {
      row.append((prefixLabel, prefixLabel.fittingSize, lineGap))
      row.append((bar.field, NSSize(width: 0, height: bar.field.fittingSize.height), 0))   /* the rest of the card */
    } else {
      if !keysLabel.isHidden { row.append((keysLabel, keysLabel.fittingSize, rowGap)) }
      if !wordLabel.isHidden {
        let room = max(1, most - row.reduce(2 * edge) { $0 + $1.size.width + $1.gap })
        /* measured as the cell draws it: a label's intrinsic size leaves out the margins it draws inside, and at that
           width a word breaks onto a second line its frame does not show */
        var s = showsPosition ? wordLabel.fittingSize : wordLabel.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: room, height: 10_000)) ?? .zero
        s.width = min(ceil(s.width) + 1, room); s.height = ceil(s.height)
        row.append((wordLabel, s, 0))
      }
    }
    let content = row.enumerated().reduce(CGFloat(0)) { $0 + $1.element.size.width + ($1.offset < row.count - 1 ? $1.element.gap : 0) }
    let tallest = row.map(\.size.height).max() ?? 0
    let cw = holdsLine ? W - 2 * i : min(most, max(h, content + 2 * edge))
    let ch = holdsLine ? h : max(h, tallest + 2 * edge)
    /* on the screen's pixels, as AppKit keeps the glass's frame: a frame between pixels never equals the one kept, and
       every update would move the capsule again */
    let capsuleFrame = backingAlignedRect(NSRect(x: i, y: H - i - ch, width: cw, height: ch), options: .alignAllEdgesNearest)
    var x = edge
    var places: [(view: NSView, frame: NSRect)] = []
    for v in row {
      let w = v.view === bar.field ? max(0, cw - x - edge) : v.size.width
      let y = v.size.height > h - 2 * edge + 0.5 && v.view === wordLabel ? edge : ((h - v.size.height) / 2).rounded()
      places.append((v.view, NSRect(x: x, y: y, width: w, height: v.size.height)))
      x += w + v.gap
    }
    let wpad = (size * 0.7).rounded(), ww = min(W * 0.6, wordAlone.fittingSize.width + 2 * wpad)
    let wordFrame = NSRect(x: W - i - ww, y: H - i - h, width: ww, height: h)
    let lx: CGFloat = W > 360 ? 40 : 16
    let lineFrame = NSRect(x: lx, y: (H * 0.18).rounded(), width: W - 2 * lx, height: h + 12)

    let wh = wordAlone.fittingSize.height
    wordAlone.frame = NSRect(x: wpad, y: ((h - wh) / 2).rounded(), width: ww - 2 * wpad, height: wh)
    wordAlone.cell?.usesSingleLineMode = true
    let lineShown = open && place == .top
    let placeFrame = backingAlignedRect(NSRect(x: px, y: H - i - h, width: pw, height: h), options: .alignAllEdgesNearest)
    self.capsuleFrame = capsuleFrame

    var pieces: [FooterGlass.Piece] = []
    if something || holdsLine { pieces.append(.init(id: 0, frame: capsuleFrame, radius: h / 2, view: clip)) }
    if alone && !word.isEmpty { pieces.append(.init(id: 1, frame: wordFrame, radius: h / 2, view: wordBox)) }
    if lineShown { pieces.append(.init(id: 2, frame: lineFrame, radius: (h + 12) / 2, view: lineRow)) }
    if placed { pieces.append(.init(id: 3, frame: placeFrame, radius: h / 2, view: placeBox)) }
    let moving = animated && window != nil && glass.on

    let close = { (a: NSRect, b: NSRect) in abs(a.minX - b.minX) < 0.5 && abs(a.minY - b.minY) < 0.5 && abs(a.width - b.width) < 0.5 && abs(a.height - b.height) < 0.5 }
    let gliding = places.filter { p in
      guard let was = shownInRow[ObjectIdentifier(p.view)], !close(was, p.frame), p.view !== bar.field else { return false }
      return p.view is Chip || (abs(was.width - p.frame.width) < 0.5 && abs(was.height - p.frame.height) < 0.5)
    }
    if moving && !gliding.isEmpty {
      for p in places where !gliding.contains(where: { $0.view === p.view }) { p.view.frame = p.frame }
      NSAnimationContext.runAnimationGroup { c in
        c.duration = Frame.glassInSeconds * Self.slow
        let g = Frame.glassCurve
        c.timingFunction = CAMediaTimingFunction(controlPoints: g.0, g.1, g.2, g.3)
        for p in gliding { p.view.animator().frame = p.frame }
      }
    } else {
      for p in places { p.view.frame = p.frame }
    }
    shownInRow = Dictionary(places.map { (ObjectIdentifier($0.view), $0.frame) }, uniquingKeysWith: { a, _ in a })
    if pieces != glass.pieces {   /* told only when it changed: every key updates the footer */
      var t = Transaction(animation: moving ? Self.curve : nil)
      t.disablesAnimations = !moving
      withTransaction(t) { glass.pieces = pieces }
    }
    let lh = placeLabel.fittingSize.height
    placeLabel.frame = NSRect(x: ppad - 2, y: ((h - lh) / 2).rounded(), width: pw - 2 * ppad + 4, height: lh)
  }

  /* ---------- the position, kept as the caret moves, the text changes and the view scrolls ---------- */
  private var resized = false   /* a resize's position queued */
  private func follow() {
    guard showsPosition, !following, let text = bar.textView else { return }
    following = true
    let select = text.onSelect, edit = text.onEdit
    text.onSelect = { [weak self] in select?(); self?.position() }
    text.onEdit = { [weak self] r, s in
      edit?(r, s)
      if let c = self?.counted, r.location < c.at { self?.counted = nil }
      DispatchQueue.main.async { self?.position() }
    }
    if let clip = text.enclosingScrollView?.contentView {
      clip.postsBoundsChangedNotifications = true
      NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.position() }
      }
    }
    /* a turn later, once: the position lays the text out, which from inside the resize grows the view again, which
       resizes it again, until the stack runs out */
    text.postsFrameChangedNotifications = true
    NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: text, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, !self.resized else { return }
        self.resized = true
        DispatchQueue.main.async { [weak self] in self?.resized = false; self?.position() }
      }
    }
  }

  /* the next line counted from it, not from the text's top: from the top, three times a key, it took 1.2 ms a key in
     the middle of a note of 1,000,000 characters */
  private var counted: Counted?
  package typealias Counted = (view: ObjectIdentifier, at: Int, line: Int)

  /// As vim's ruler says them: "8,29 · top". `counted` is a line known in this text, and becomes the caret's.
  package static func position(of text: NSTextView, counted: inout Counted?) -> String {
    let ns = text.string as NSString, head = min(text.selectedRange().location, ns.length)
    let known = counted.flatMap { $0.view == ObjectIdentifier(text) && $0.at <= ns.length ? $0 : nil }
    let line = Self.line(of: head, in: ns, from: known)
    counted = (ObjectIdentifier(text), head, line)
    var start = head
    while start > 0 && ns.character(at: start - 1) != 10 { start -= 1 }
    /* vim's Top, Bot and All; else how far the view has scrolled of the most it can, the room kept under the glass not
       counted */
    var view = "all"
    if let sv = text.enclosingScrollView, let tc = text.textContainer {
      let clip = sv.contentView, inset = clip.contentInsets, o = text.textContainerOrigin
      let shownTop = clip.bounds.minY + inset.top, shownBottom = clip.bounds.maxY - inset.bottom
      /* the text's foot from the view's own height, which the text system keeps to the text, never from laying the
         whole text out: at each scroll and resize that layout took a long note's every frame of a card's slide (620 of
         716 samples) */
      _ = tc
      let first = o.y, last = text.bounds.height - text.textContainerInset.height
      /* the text's own face, never a hidden mark's tenth of a point (the view's font is its first character's) */
      let face = [text.typingAttributes[.font] as? NSFont, text.font].compactMap { $0 }.first { $0.pointSize >= 1 } ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)
      let lineHeight = face.pointSize * 1.2
      /* a line in view once its top is shown (the first line: its foot), as vim counts */
      /* a TextKit 2 view is never asked for its layout manager, which would turn it back */
      let head: NSRect
      if let tlm = text.textLayoutManager {
        var first = NSRect.zero
        if ns.length > 0 { tlm.enumerateTextLayoutFragments(from: tlm.documentRange.location, options: [.ensuresLayout]) { f in first = f.textLineFragments.first.map { $0.typographicBounds.offsetBy(dx: f.layoutFragmentFrame.minX, dy: f.layoutFragmentFrame.minY) } ?? f.layoutFragmentFrame; return false } }
        head = first
      } else { head = ns.length > 0 ? text.layoutManager!.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil) : .zero }
      let atTop = o.y + head.maxY >= shownTop + 1 || first >= shownTop - 1, atBottom = last - lineHeight <= shownBottom - 1
      let range = last + text.textContainerInset.height - (shownBottom - shownTop)
      view = atTop && atBottom ? "all" : atTop ? "top" : atBottom ? "bot" : "\(min(99, max(1, Int((100 * shownTop / max(1, range)).rounded()))))%"
    }
    return "\(line),\(head - start + 1) · \(view)"
  }

  /// From 1.
  package static func line(of at: Int, in ns: NSString, from known: Counted?) -> Int {
    let (a, b) = known.map { $0.at <= at ? ($0.at, at) : (at, $0.at) } ?? (0, at)
    var n = 0, i = a, buf = [unichar](repeating: 0, count: 4096)
    while i < b {
      let len = min(buf.count, b - i)
      ns.getCharacters(&buf, range: NSRange(location: i, length: len))
      for k in 0..<len where buf[k] == 10 { n += 1 }
      i += len
    }
    guard let known else { return 1 + n }
    return known.at <= at ? known.line + n : known.line - n
  }

  private func position() {
    let now = showsPosition && bar.textView != nil ? Self.position(of: bar.textView!, counted: &counted) : ""
    guard now != placeText else { return }
    placeText = now
    placeLabel.stringValue = now
    update(animated: false)
  }
}

package final class Chip: NSView {
  private let label = NSTextField(labelWithString: "")
  private var ground: NSColor = .clear
  private var height: CGFloat = 22
  package init() {
    super.init(frame: .zero)
    wantsLayer = true
    layer?.cornerCurve = .continuous
    addSubview(label)
  }
  package func type(_ font: NSFont, height: CGFloat) {
    label.font = font; self.height = height; layer?.cornerRadius = height / 2
    invalidateIntrinsicContentSize(); needsLayout = true
  }
  package required init?(coder: NSCoder) { fatalError() }
  package func set(_ text: String, _ ground: NSColor, _ ink: NSColor) {
    label.stringValue = text; label.textColor = ink; self.ground = ground
    invalidateIntrinsicContentSize(); needsLayout = true; needsDisplay = true
  }
  package override var wantsUpdateLayer: Bool { true }
  package override func updateLayer() { effectiveAppearance.performAsCurrentDrawingAppearance { layer?.backgroundColor = ground.cgColor } }
  private var pad: CGFloat { (height * 0.45).rounded() }
  package override var intrinsicContentSize: NSSize { NSSize(width: label.intrinsicContentSize.width + 2 * pad, height: height) }
  package override func layout() {
    super.layout()
    let s = label.intrinsicContentSize
    /* a label draws its text 2 in from its left edge but is measured without it, and clips at its right edge */
    label.frame = NSRect(x: pad - 2, y: ((bounds.height - s.height) / 2).rounded(), width: s.width + 4, height: s.height)
  }
}

/* ---------- the footer's glass, SwiftUI's ---------- */
/* frames in the footer's flipped coordinates */
@MainActor package final class FooterGlass: ObservableObject {
  package struct Piece: Identifiable, Equatable {
    package let id: Int; package let frame: CGRect; package let radius: CGFloat; package let view: NSView
    package static func == (a: Piece, b: Piece) -> Bool { a.id == b.id && a.frame == b.frame && a.radius == b.radius && a.view === b.view }
    package init(id: Int, frame: CGRect, radius: CGFloat, view: NSView) { self.id = id; self.frame = frame; self.radius = radius; self.view = view }
  }
  @Published package var pieces: [Piece] = []
  @Published package var on = true
}

package struct FooterHeld: NSViewRepresentable {
  package let view: NSView
  package func makeNSView(context: Context) -> NSView { view }
  package func updateNSView(_ v: NSView, context: Context) {}
}

/* a piece's view at its whole size at once and the glass moved to it, so that what it holds shows as the glass reaches
   it; spacing 0, so that pieces side by side stay two */
package struct FooterGlassView: View {
  @ObservedObject package var glass: FooterGlass
  package var body: some View {
    GlassGroup(spacing: 0) {
      ZStack(alignment: .topLeading) {
        Color.clear
        if glass.on {
          ForEach(glass.pieces) { p in
            let shape = RoundedRectangle(cornerRadius: p.radius, style: .continuous)
            FooterHeld(view: p.view)
              .frame(width: p.frame.width, height: p.frame.height)
              .transaction { $0.animation = nil }
              .frame(width: p.frame.width, height: p.frame.height, alignment: .topLeading)
              .clipShape(shape)
              .rimmedGlass(.clear, in: shape)
              .glassTransition(.materialize)
              .offset(x: p.frame.minX, y: p.frame.minY)
          }
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    .ignoresSafeArea()
  }
}
