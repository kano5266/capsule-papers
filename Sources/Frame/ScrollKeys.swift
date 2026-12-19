/* Vimium's scrolling keys (j k h l, d u, gg G), its step of 60 points and its choice of what scrolls, of the views an
   app allows: the scroll view around what has the keys, else the first that scrolls, the largest views searched first
   (scroller.js). A list with the keys moves its selection instead. A step under a fifth of the view cuts, as Preview's
   arrow keys do, so what is drawn stays sharp; longer moves glide, as the eye loses its line when text jumps */
import AppKit

@MainActor public final class ScrollKeys: NSObject {
  public static let shared = ScrollKeys()

  /// Whether the keys scroll in a window: an app's own setting, or its choice of windows.
  public var isEnabled: (NSWindow) -> Bool = { _ in true }
  /// Which scroll views the keys move, usually a window's main one; all by default. A list with the keys moves its
  /// selection whatever this says; a view left out keeps its other keys while it has them, as a list's letters choose
  /// its rows.
  public var shouldScroll: (NSScrollView) -> Bool = { _ in true }
  /// Points on the screen that j, k, h and l move.
  public var step: CGFloat = 60

  private var installed: Any?
  package var pendingG = false

  /// Taken before the window's views, as `Hints.install()` is; left alone while a text is edited or a web page has the
  /// keys.
  public func install() {
    guard installed == nil else { return }
    installed = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
      guard let self, let w = e.window, w === NSApp.keyWindow, self.key(e, in: w) else { return e }
      return nil
    }
  }

  /// Whether the key was taken.
  package func key(_ e: NSEvent, in w: NSWindow) -> Bool {
    let afterG = pendingG
    pendingG = false
    guard isEnabled(w), !Hints.shared.isOpen, w.attachedSheet == nil,
          e.modifierFlags.intersection([.command, .control, .option]).isEmpty,
          let k = e.charactersIgnoringModifiers, k.count == 1, !Hints.takesLetters(w.firstResponder) else { return false }
    let r = w.firstResponder

    if let list = r as? NSTableView {
      if let arrow = Self.arrows[k] { send(arrow, to: list); return true }
      if k == "g" { if afterG { Hints.choose(list, 0, in: w) } else { pendingG = true }; return true }
      if k == "G" { Hints.choose(list, list.numberOfRows - 1, in: w); return true }
    }

    guard let s = scroller(for: r, in: w) else { return false }
    switch k {
    case "j": glide(s, by: NSPoint(x: 0, y: step), held: e.isARepeat)
    case "k": glide(s, by: NSPoint(x: 0, y: -step), held: e.isARepeat)
    case "h": glide(s, by: NSPoint(x: -step, y: 0), held: e.isARepeat)
    case "l": glide(s, by: NSPoint(x: step, y: 0), held: e.isARepeat)
    case "g": if afterG { toEnd(s, false) } else { pendingG = true }
    case "G": toEnd(s, true)
    /* a focused button or pop-up is pressed by the space bar */
    case " " where r is NSControl && !(r is NSTableView): return false
    default: return page(k, e, s)
    }
    return true
  }

  private func page(_ k: String, _ e: NSEvent, _ s: NSScrollView) -> Bool {
    let height = s.contentView.frame.height
    switch k {
    case "d": glide(s, by: NSPoint(x: 0, y: height / 2), in: 0.2)
    case "u": glide(s, by: NSPoint(x: 0, y: -height / 2), in: 0.2)
    case " ": glide(s, by: NSPoint(x: 0, y: (e.modifierFlags.contains(.shift) ? -0.9 : 0.9) * height), in: 0.2)
    default: return false
    }
    return true
  }

  /* an outline collapses and expands its rows by ← and → */
  private static let arrows: [String: (key: Int, code: UInt16)] = [
    "j": (NSDownArrowFunctionKey, 125), "k": (NSUpArrowFunctionKey, 126),
    "h": (NSLeftArrowFunctionKey, 123), "l": (NSRightArrowFunctionKey, 124)]
  private func send(_ arrow: (key: Int, code: UInt16), to list: NSTableView) {
    guard let scalar = UnicodeScalar(arrow.key) else { return }
    let c = String(Character(scalar))
    guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.numericPad, .function],
                                   timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: list.window?.windowNumber ?? 0,
                                   context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false,
                                   keyCode: arrow.code) else { return }
    list.keyDown(with: e)
  }

  /* ---------- what scrolls ---------- */

  /* inside a view left out, and in none allowed around it, the keys are that view's */
  private func scroller(for r: NSResponder?, in w: NSWindow) -> NSScrollView? {
    let list = (r as? NSTableView)?.enclosingScrollView
    var v = r as? NSView, inside = false
    while let x = v {
      if let s = x as? NSScrollView, s === list || Self.scrolls(s) {
        if shouldScroll(s) { return s }
        inside = true
      }
      v = x.superview
    }
    return inside ? nil : w.contentView.flatMap(firstScrolling)
  }
  private func firstScrolling(in v: NSView) -> NSScrollView? {
    if let s = v as? NSScrollView, Self.scrolls(s), shouldScroll(s) { return s }
    let shown = v.subviews.filter { !$0.isHidden && $0.alphaValue > 0 }
    for c in shown.sorted(by: { Self.area($0) > Self.area($1) }) { if let s = firstScrolling(in: c) { return s } }
    return nil
  }
  /* a window never on a screen gives every view its whole frame as visible */
  private static func area(_ v: NSView) -> CGFloat { let r = v.visibleRect.intersection(v.bounds); return r.width * r.height }
  private static func scrolls(_ s: NSScrollView) -> Bool {
    guard !s.isHiddenOrHasHiddenAncestor, let doc = s.documentView else { return false }
    let clip = s.contentView.bounds
    return doc.frame.height > clip.height + 1 || doc.frame.width > clip.width + 1
  }

  /* ---------- the motion ---------- */

  /// Down and right for positive, in points on the screen.
  private func glide(_ s: NSScrollView, by d: NSPoint, in duration: CFTimeInterval? = nil, held: Bool = false) {
    let clip = s.contentView
    let scale = clip.frame.height / max(1, clip.bounds.height)
    let from = gliding.flatMap { $0.view === s ? $0.to : nil } ?? clip.bounds.origin
    let to = Self.clamped(s, NSPoint(x: from.x + d.x / scale, y: from.y + (clip.isFlipped ? d.y : -d.y) / scale))
    move(s, to: to, in: duration, held: held, step: max(abs(d.x), abs(d.y)))
  }
  /* past the document, clamped back to its end, the scroll view's insets included */
  private func toEnd(_ s: NSScrollView, _ end: Bool) {
    guard let doc = s.documentView else { return }
    let clip = s.contentView
    let y = end == clip.isFlipped ? doc.frame.maxY : doc.frame.minY - clip.bounds.height
    stop()
    Self.set(s, Self.clamped(s, NSPoint(x: clip.bounds.origin.x, y: y)))
  }
  private static func clamped(_ s: NSScrollView, _ o: NSPoint) -> NSPoint {
    let clip = s.contentView
    return clip.constrainBoundsRect(NSRect(origin: o, size: clip.bounds.size)).origin
  }
  private static func set(_ s: NSScrollView, _ o: NSPoint) {
    s.contentView.scroll(to: o)
    s.reflectScrolledClipView(s.contentView)
  }

  /* half a window of about 1000 points in 0.2 s */
  private static let glideSpeed: CGFloat = 2500
  private static let cutBelow: CGFloat = 0.2
  private var gliding: (view: NSScrollView, from: NSPoint, to: NSPoint, start: CFTimeInterval, duration: CFTimeInterval,
                        steady: Bool, set: NSPoint)?
  private var link: CADisplayLink?

  private func move(_ s: NSScrollView, to: NSPoint, in duration: CFTimeInterval?, held: Bool, step: CGFloat) {
    if let g = gliding, g.view !== s { stop() }
    let clip = s.contentView, at = clip.bounds.origin
    guard abs(to.x - at.x) > 0.5 || abs(to.y - at.y) > 0.5 else { return }
    if s.window?.isVisible != true || (duration == nil && step < Self.cutBelow * clip.frame.height) {
      stop(); Self.set(s, to); return
    }
    let scale = clip.frame.height / max(1, clip.bounds.height)
    let onScreen = hypot(to.x - at.x, to.y - at.y) * scale
    let time = held ? NSEvent.keyRepeatInterval * 1.2 : duration ?? min(0.2, onScreen / Self.glideSpeed)
    gliding = (s, at, to, CACurrentMediaTime(), time, held, at)
    if link == nil {
      let l = s.displayLink(target: self, selector: #selector(advance(_:)))
      l.add(to: .main, forMode: .common); link = l
    }
  }
  @objc private func advance(_ l: CADisplayLink) {
    guard let g = gliding else { stop(); return }
    let now = g.view.contentView.bounds.origin
    /* scrolled by something else meanwhile: that wins */
    guard abs(now.x - g.set.x) < 0.5, abs(now.y - g.set.y) < 0.5 else { stop(); return }
    let t = min(1, (CACurrentMediaTime() - g.start) / g.duration), eased = g.steady ? t : 1 - pow(1 - t, 3)
    Self.set(g.view, NSPoint(x: g.from.x + (g.to.x - g.from.x) * eased, y: g.from.y + (g.to.y - g.from.y) * eased))
    gliding?.set = g.view.contentView.bounds.origin
    if t >= 1 { stop() }
  }
  private func stop() {
    gliding = nil; link?.invalidate(); link = nil
  }
}
