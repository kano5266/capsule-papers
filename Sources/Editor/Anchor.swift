/* the lines in view held still: TextKit 1 laid out non-contiguously estimates the text above the screen again whenever
   the width changes or the layout is filled in, and the scroll position is a distance from the text's top, so the lines
   in view moved with each estimate. Held as CodeMirror holds a reference line and a browser its scroll anchor; the
   reader's own scrolling is never corrected. In a drag the line read moves 0 to 1 pt, against hundreds when AppKit's
   own scrolls were taken for the reader's. A TextKit 2 view must never be asked for a layout manager */
import AppKit

open class AnchoredTextView: VimTextView {
  package lazy var anchor = ViewAnchor(self)
  public override func viewDidEndLiveResize() { super.viewDidEndLiveResize(); anchor.liveResizeEnded() }
  public override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); anchor.watch() }
  public override func viewWillDraw() { anchor.hold(); super.viewWillDraw() }
  /* the text tracks a click and its drag inside mouseDown until the mouse is let go */
  open override func mouseDown(with e: NSEvent) { anchor.dragging += 1; super.mouseDown(with: e); anchor.dragging -= 1 }
  open override func setFrameSize(_ s: NSSize) { anchor.resizing += 1; super.setFrameSize(s); anchor.resizing -= 1 }
  open override func textStorage(_ storage: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions, range: NSRange, changeInLength delta: Int) {
    super.textStorage(storage, didProcessEditing: mask, range: range, changeInLength: delta)
    if mask.contains(.editedCharacters) { anchor.edited(range, changeInLength: delta) }
    anchor.changed(range)
  }

  /// The find's place gone to (Find.swift), inked over the marks.
  private var markedNow: NSRange?
  package var markedPlace: NSRange? { markedNow }
  package override func mark(_ ranges: [NSRange]) {
    if let was = markedNow { unink(was) }
    markedNow = nil
    super.mark(ranges)
  }
  @discardableResult package override func markShown(force: Bool = false) -> Bool {
    let again = super.markShown(force: force)
    if again, let now = markedNow { paintCurrent(now) }
    return again
  }
  package func markCurrent(_ range: NSRange?) {
    let length = (string as NSString).length
    let was = markedNow.flatMap { NSMaxRange($0) <= length ? $0 : nil }, now = range.flatMap { NSMaxRange($0) <= length ? $0 : nil }
    markedNow = now
    if let was {
      unink(was)
      if let tlm = textLayoutManager, let tr = textRange(was) { tlm.addRenderingAttribute(.backgroundColor, value: Self.found, for: tr) }
      else if let lm = layoutManager { lm.addTemporaryAttribute(.backgroundColor, value: Self.found, forCharacterRange: was) }
    }
    if let now { markShown(); paintCurrent(now) }
    didMark()
  }
  private func unink(_ r: NSRange) {
    guard NSMaxRange(r) <= (string as NSString).length else { return }
    if let tlm = textLayoutManager, let tr = textRange(r) { tlm.removeRenderingAttribute(.foregroundColor, for: tr) }
    else if let lm = layoutManager { lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: r) }
  }
  private func paintCurrent(_ now: NSRange) {
    guard paintsMark(now) else { return }
    let ink = NSColor(white: 0.11, alpha: 1)
    /* a live note keeps an object's source under its drawing in no colour, or markup at a tenth of a point */
    var seen: [NSRange] = []
    if let storage = textStorage {
      storage.enumerateAttributes(in: now, options: []) { a, r, _ in
        let clear = ((a[.foregroundColor] as? NSColor)?.alphaComponent ?? 1) < 0.05, tiny = ((a[.font] as? NSFont)?.pointSize ?? 12) < 1
        if !clear && !tiny { seen.append(r) }
      }
    }
    if let tlm = textLayoutManager {
      for r in seen { if let tr = textRange(r) { tlm.addRenderingAttribute(.backgroundColor, value: NSColor.findHighlightColor, for: tr); tlm.addRenderingAttribute(.foregroundColor, value: ink, for: tr) } }
    } else if let lm = layoutManager {
      for r in seen { lm.addTemporaryAttribute(.backgroundColor, value: NSColor.findHighlightColor, forCharacterRange: r); lm.addTemporaryAttribute(.foregroundColor, value: ink, forCharacterRange: r) }
    }
  }
}

@MainActor package final class ViewAnchor {
  private weak var view: NSTextView?
  private weak var watched: NSScrollView?
  private var observers: [NSObjectProtocol] = []
  private var line: (char: Int, offset: CGFloat)?   /* the first line in view: a character of it, and its distance from the top */
  private var atEnd = false
  private var holding = false, scrolling = false
  private var held = NSSize.zero                    /* the view's size when the line was last held or noted */
  private var moved = false                         /* the text before the line changed (its characters or its look) since */
  private var scrolled = false                      /* since the last frame */
  private var editedAfter = false                   /* the text after the line edited since */
  private var ended = false                         /* a window's live resize just ended */
  package var resizing = 0                                  /* the view's own size changing: the clip view's scroll then is AppKit's */
  package var dragging = 0                                  /* a selection being dragged: AppKit's scrolls toward the pointer are the reader's */
  package private(set) var corrections = 0, corrected: CGFloat = 0   /* read by trials */

  package init(_ view: NSTextView) { self.view = view }

  package func watch() {
    guard let sv = view?.enclosingScrollView, sv !== watched else { return }
    observers.forEach { NotificationCenter.default.removeObserver($0) }
    watched = sv
    sv.contentView.postsBoundsChangedNotifications = true
    let nc = NotificationCenter.default
    observers = [
      nc.addObserver(forName: NSView.boundsDidChangeNotification, object: sv.contentView, queue: .main) { [weak self, weak clip = sv.contentView] _ in
        MainActor.assumeIsolated {
          /* whose scroll it was is decided before the next frame (hold): AppKit scrolls by itself as the layout changes
             (the clip view kept within a new size, the caret kept in view), several times a frame of a drag */
          guard let self, !self.holding, clip != nil else { return }
          self.scrolled = true
          /* a selection dragged past the text's edge scrolls the text toward the pointer, the reader's scroll: taken
             for AppKit's at the next frame, it is put back whenever the selection restyles a line above the one held,
             as dragging up does at every step (the pointer held 30 pt over the text for 1.5 s: the text stood still
             five times and went up 1,704 characters, against never and 2,710) */
          if self.dragging > 0 { self.note() }
        }
      },
      nc.addObserver(forName: NSScrollView.willStartLiveScrollNotification, object: sv, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.scrolling = true }
      },
      nc.addObserver(forName: NSScrollView.didEndLiveScrollNotification, object: sv, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.scrolling = false; self?.note() }
      },
    ]
  }

  /// Nothing while hidden or off the window (a card slid away), where there is no line in view.
  package func note() {
    guard !holding, resizing == 0, let view, view.textLayoutManager == nil, !view.isHiddenOrHasHiddenAncestor, let lm = view.layoutManager,
          let tc = view.textContainer, let clip = view.enclosingScrollView?.contentView, (view.string as NSString).length > 0 else { return }
    let v = view.visibleRect
    guard !v.isEmpty, v.height >= clip.bounds.height - 1 else { return }
    atEnd = clip.bounds.maxY >= view.frame.height - 2
    let o = view.textContainerOrigin
    let g = lm.glyphIndex(for: NSPoint(x: 0, y: max(0, v.minY - o.y)), in: tc)
    line = (lm.characterIndexForGlyph(at: g), lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil).minY + o.y - v.minY)
    held = view.frame.size
  }

  package func hold() {
    guard let view, view.textLayoutManager == nil, !view.isHiddenOrHasHiddenAncestor, let lm = view.layoutManager else { return }
    guard !scrolling, let a = line, let clip = view.enclosingScrollView?.contentView else { return }
    /* the text before the line counts as well as the size: TextKit gives the view its new height only as it draws, so
       the size alone misses the frame where the live view dresses what is above anew. Not at every frame: that cost a
       long note 10 ms more each time it was dressed */
    let size = view.frame.size
    let layout = size.width != held.width || moved || (size.height != held.height && !editedAfter) || ended
    held = size; moved = false; editedAfter = false; ended = false
    guard layout else {
      if scrolled { scrolled = false; note() }
      return
    }
    scrolled = false
    let n = (view.string as NSString).length
    guard n > 0 else { return }
    let most = max(0, view.frame.height - clip.bounds.height)
    let want: CGFloat
    if atEnd { want = most }
    else {
      let y = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: min(a.char, n - 1)), effectiveRange: nil).minY + view.textContainerOrigin.y
      want = min(max(0, y - a.offset), most)
    }
    guard abs(want - clip.bounds.minY) > 0.5 else { return }
    holding = true
    corrections += 1; corrected += want - clip.bounds.minY
    clip.scroll(to: NSPoint(x: clip.bounds.minX, y: want))
    view.enclosingScrollView?.reflectScrolledClipView(clip)
    holding = false
  }

  /// As a live resize ends AppKit lays the views out once more and scrolls the text by itself, drawing no frame between.
  package func liveResizeEnded() {
    ended = true; hold()
    DispatchQueue.main.async { [weak self] in self?.ended = true; self?.hold() }
  }

  package func changed(_ range: NSRange) {
    guard let a = line else { return }
    if range.location <= a.char { moved = true } else { editedAfter = true }
  }

  /// `range` is in the text after the edit, as the text storage reports it.
  package func edited(_ range: NSRange, changeInLength delta: Int) {
    guard let a = line, range.location < a.char else { return }
    line = (max(range.location, a.char + delta), a.offset)
  }
}
