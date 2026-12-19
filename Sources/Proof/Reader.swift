// Nothing here names a window's toolbar, title or menus: Proof's window and Papers' reader tab both hold it.
import AppKit
import PDFKit
import CoreImage
import ProofCore
import CommonPDF

extension NSLayoutConstraint { func named(_ id: String) -> NSLayoutConstraint { identifier = id; return self } }

// ---------- the look ----------

/// The system's colour behind pages, as Preview's.
enum Look {
    static func ground(in appearance: NSAppearance) -> NSColor {
        var c = NSColor(srgbRed: 0.9, green: 0.9, blue: 0.9, alpha: 1)
        appearance.performAsCurrentDrawingAppearance { c = NSColor.underPageBackgroundColor.usingColorSpace(.sRGB) ?? c }
        return c
    }
    static let mark = NSColor(calibratedRed: 1.0, green: 0.84, blue: 0.25, alpha: 0.45)
}

// ---------- the page ----------

/// PDFKit's document analysis: macOS 14's text recognition and form detection, run over every page in the background
/// for apps built with the macOS 14 SDK or later. On a PDF with text of its own it finds nothing to add and holds up to
/// 140 MB a paper (a bare PDFView fitted in 760 by 980: 132 MB on a typical paper with it, 88 without; 123 to 231 MB on
/// a 23 MB paper with it, 85 without). Kept for a scanned PDF, its first pages with no text, where it makes the
/// pictured words selectable and found. Not in PDFKit's headers: set only where the view answers to it.
enum DocumentAnalysis {
    /// Whether the PDF is a scan: its first pages without text of their own, told by their fonts. Reading the pages'
    /// text held the main thread 7 ms a paper on average when a tab opened, far more on some; the fonts take 0.02 ms
    /// and gave the same answer on 97 PDFs and a scan.
    static func scanned(_ doc: PDFDocument?) -> Bool {
        doc.map { d in (0..<min(d.pageCount, 3)).allSatisfy { i in d.page(at: i)?.pageRef.flatMap(resources).map { !fonts(in: $0, depth: 0) } ?? true } } ?? false
    }
    /// A page's resources, its own or inherited from the page tree above it.
    private static func resources(_ page: CGPDFPage) -> CGPDFDictionaryRef? {
        var node: CGPDFDictionaryRef? = page.dictionary
        while let n = node {
            var r: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(n, "Resources", &r) { return r }
            var up: CGPDFDictionaryRef?
            node = CGPDFDictionaryGetDictionary(n, "Parent", &up) ? up : nil
        }
        return nil
    }
    /// Fonts in the resources, or in those of the forms they draw (a figure included by pdfTeX is one), three deep.
    private static func fonts(in res: CGPDFDictionaryRef, depth: Int) -> Bool {
        var f: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(res, "Font", &f), let f, CGPDFDictionaryGetCount(f) > 0 { return true }
        var x: CGPDFDictionaryRef?
        guard depth < 3, CGPDFDictionaryGetDictionary(res, "XObject", &x), let x else { return false }
        var found = false
        CGPDFDictionaryApplyBlock(x, { _, obj, _ in
            var stream: CGPDFStreamRef?
            guard CGPDFObjectGetValue(obj, .stream, &stream), let stream, let d = CGPDFStreamGetDictionary(stream) else { return true }
            var kind: UnsafePointer<CChar>?
            var r: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetName(d, "Subtype", &kind), let kind, String(cString: kind) == "Form",
                  CGPDFDictionaryGetDictionary(d, "Resources", &r), let r, fonts(in: r, depth: depth + 1) else { return true }
            found = true
            return false
        }, nil)
        return found
    }
    @discardableResult static func set(_ view: PDFView, for doc: PDFDocument?) -> Bool {
        let scanned = scanned(doc)
        guard view.responds(to: NSSelectorFromString("setDocumentAnalysisEnabled:")) else { return scanned }
        view.setValue(scanned, forKey: "documentAnalysisEnabled")
        return scanned
    }
}

/// Where the reader's page may sit across: a page narrower than the room centred in it, a wider one kept between the
/// insets, the room measured across the scroll view's whole width less its insets. AppKit's NSClipView keeps this rule
/// with a trackpad's scroller (macOS 27, measured within 1e-12), but a mouse's scroller narrows the clip by its strip,
/// which the right inset holds so that PDFKit fits the page beside it (Reader.noInset), and AppKit then measured the
/// room from the narrower clip: the page sat 8.5 to 15 points left. macOS 26's PDFKit scrolls its pages in a
/// PDFClipView of its own, which placed them as if the left inset (the column's room) were not there: 300 points of
/// inset put a fitted or zoomed-out page 300 points left of the room's middle, and a zoomed-in page's first 300 points
/// could not be scrolled out from under the column. Neither is public to patch, so the reader and the diff's sides
/// scroll in a clip view of their own (CentringClip.adopt, a public setter), which keeps the rule for the reader's page
/// alone; macOS 26.6 with a mouse's scroller, measured without it: a fitted page 9.8 points left, a zoomed-out one
/// 132.5 and 150.3 from the room's sides. Up and down, 26's PDFClipView, whose document view runs from the foot up,
/// takes the bottom inset off the top's limit: with the diff's 40-point bar a place near the document's top was set 40
/// points short (0.034 of a page at 147 %), and its two sides, each following the other, crept toward the top. Every
/// PDF view's clip with a document view not flipped is kept between the document's foot less the bottom inset and its
/// top plus the top inset, as 27's clip keeps a flipped one. The insets are the scroll view's, in points, taken at the
/// asked rectangle's scale: in an animated magnification the clip's own are still at the old scale when it asks. A
/// slide of a PDF view's room or width told to it as a live resize. Outside one PDFKit begins its tiles again at every
/// zoom the slide fits the page to, and on a dense page parts of it show white through the slide; inside one it
/// stretches the tiles it has and draws them again once, at the end (NSView's viewWillStartLiveResize and
/// viewDidEndLiveResize, which its page views take). Ended 0.15 s after the last step; never while the window is in a
/// live resize of its own.
@MainActor final class LiveSlide {
    private let views: () -> [NSView]
    private var end: DispatchWorkItem?
    var on: Bool { end != nil }
    init(_ views: @escaping () -> [NSView]) { self.views = views }
    func step(in window: NSWindow?) {
        guard window?.inLiveResize != true else { return }
        if let end { end.cancel() } else { views().forEach { Self.tell($0, true) } }
        let e = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.end = nil
            self.views().forEach { Self.tell($0, false) }
        }
        end = e
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: e)
    }
    private static func tell(_ v: NSView, _ on: Bool) {
        if on { v.viewWillStartLiveResize() } else { v.viewDidEndLiveResize() }
        v.subviews.forEach { tell($0, on) }
    }
}

final class CentringClip: NSClipView {
    /// In place of the clip PDFKit made for the scroll view, its document view, insets and place kept; before Proof's
    /// own watches of the clip's bounds, as what watches the one it replaces hears nothing more. A scroll view with no
    /// document view yet takes it too: PDFKit gives it one later, into this clip
    static func adopt(_ s: NSScrollView) {
        let old = s.contentView
        guard !(old is CentringClip) else { return }
        let c = CentringClip(frame: old.frame), doc = s.documentView, insets = s.contentInsets, at = old.bounds.origin
        c.drawsBackground = old.drawsBackground
        c.backgroundColor = old.backgroundColor
        /* PDFScrollView lays its pages out only on its first clip's bounds and frame notifications (both its
           boundsDidChange): without them a page scrolled into view stays blank but for its links, and a resize goes
           unheard (macOS 15.7.7, 26.6.2, 27.2). The clip's key-value watches AppKit moves to this one itself */
        c.postsBoundsChangedNotifications = true
        c.postsFrameChangedNotifications = true
        c.former = old
        c.relays = CentringClip.relayed.map { name in
            NotificationCenter.default.addObserver(forName: name, object: c, queue: nil) { [weak c] _ in
                MainActor.assumeIsolated { if let old = c?.former { NotificationCenter.default.post(name: name, object: old) } }
            }
        }
        s.contentView = c
        if let doc { s.documentView = doc }
        s.contentInsets = insets
        c.scroll(to: at)
        s.reflectScrolledClipView(c)
    }
    static let relayed = [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification]
    private var former: NSClipView?
    private var relays: [NSObjectProtocol] = []
    isolated deinit { relays.forEach { NotificationCenter.default.removeObserver($0) } }
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var r = super.constrainBoundsRect(proposed)
        guard let s = superview as? NSScrollView, s.superview is PDFView, let docView = documentView, frame.width > 0 else { return r }
        let doc = docView.frame
        if !docView.isFlipped {
            let k = proposed.height / max(1, frame.height), top = s.contentInsets.top * k, bottom = s.contentInsets.bottom * k
            if doc.height + top + bottom > proposed.height {
                r.origin.y = min(max(proposed.origin.y, doc.minY - bottom), doc.maxY + top - proposed.height)
            }
        }
        guard s.superview is ProofView else { return r }
        let k = proposed.width / frame.width, left = s.contentInsets.left * k
        let room = (s.frame.width - s.contentInsets.left - s.contentInsets.right) * k
        r.origin.x = doc.width <= room ? doc.minX - left - (room - doc.width) / 2
                                       : min(max(proposed.origin.x, doc.minX - left), doc.maxX - left - room)
        return r
    }
}

final class ProofView: PDFView {
    var onBackward: ((Int, CGPoint) -> Void)?
    var onSearchKey: (() -> Void)?
    var onSearchEsc: (() -> Bool)?   // Esc on the page: the host's open search ended, if one is
    var onStep: (() -> Void)?
    var selectingMatch = false
    var onInvert: (() -> Void)?
    var onRotate: ((Int) -> Void)?
    @objc func rotateLeft(_ sender: Any?) { onRotate?(-90) }
    @objc func rotateRight(_ sender: Any?) { onRotate?(90) }
    var onContents: (() -> Void)?
    var onPages: (() -> Void)?
    private var pendingG = false
    private var count = ""   // a count typed before G or gg: the page to go to (12G), as vim's line
    var matches: [PDFSelection] = [], matchAt = -1
    /* the matches highlighted a page at a time, only the pages shown and one either side, each page's in one selection:
       PDFKit's highlightedSelections costs per selection it is given (react-native-better-pdf #29 measured macOS
       PDFKit, 204 ms for 120,000), and every match given at once held the window 1.4 s on "e" in a 550-page PDF */
    private var matchesOn: [Int: [Int]] = [:]   // a page's matches, by their place in matches
    private var pageMarks: [Int: PDFSelection] = [:]
    private var marked: [Int] = []
    var tool: Tool?
    var onToolDown: ((NSEvent) -> Void)?
    var onEsc: ((Bool) -> Void)?   // Esc on the page: true with a tool chosen (put away), false with nothing to clear (the rail folds)
    /// Option and a press: true when the reader drew an area with it (its Chat's); else PDFKit's, as any press.
    var onAreaDown: ((NSEvent) -> Bool)?
    /// A press without Option, before anything else: an area drawn earlier put away.
    var onPlainDown: (() -> Void)?
    /// In the view's points; nil when a click, a key or a scroll comes.
    var onPointer: ((NSPoint?) -> Void)?
    var onPointerLeft: (() -> Void)?
    /// A press, first: true when it was answered (a mention found, followed as a link is: Cite.swift).
    var onPress: ((NSPoint) -> Bool)?
    private var pointerArea: NSTrackingArea?
    /// Its own tracking area, so that the pointer's leaving is told (PDFKit's own areas tell its moves), in any window
    /// state: Proof is read beside the editor, the editor in front.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let a = pointerArea { removeTrackingArea(a) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(a); pointerArea = a
    }
    override func mouseExited(with e: NSEvent) { super.mouseExited(with: e); onPointerLeft?(); onHover?(nil) }
    /// The pointer moved, in the window's points, with a tool or none; nil on a press or out of the view (NoteHover).
    var onHover: ((NSPoint?) -> Void)?
    override func scrollWheel(with e: NSEvent) { onPointer?(nil); super.scrollWheel(with: e) }

    override var acceptsFirstResponder: Bool { true }

    var scroller: NSScrollView? {
        func find(_ v: NSView) -> NSScrollView? { if let s = v as? NSScrollView { return s }; for c in v.subviews { if let s = find(c) { return s } }; return nil }
        return find(self)
    }

    /// The scroll view's insets in the page's points, as the scroll is: they are the screen's, and PDFKit zooms by the
    /// scroll view's magnification, so the clip's bounds are the page's.
    func pageInsets(_ s: NSScrollView) -> NSEdgeInsets {
        let m = max(0.01, s.magnification), i = s.contentInsets
        return NSEdgeInsets(top: i.top / m, left: i.left / m, bottom: i.bottom / m, right: i.right / m)
    }
    /// In the page's points, the same at any zoom: x the middle of the pages' room, as Zathura and Sioyek keep it, so a
    /// place carried to another width stays centred; line the depth of the window's top edge.
    struct ReadingPlace: Equatable { var x: CGFloat; var line: CGFloat }
    /// Inside a change of the view's size: PDFKit fits the page again there, before anyone is told of the new width,
    /// and the scroll that makes is not the reader's.
    private(set) var resizingFrame = false
    override func setFrameSize(_ s: NSSize) { resizingFrame = true; super.setFrameSize(s); resizingFrame = false }
    var readingPlace: ReadingPlace? {
        guard let s = scroller, s.documentView != nil else { return nil }
        return ReadingPlace(x: s.contentView.bounds.origin.x + middleAcross(s), line: s.topDepth)
    }
    func setReadingPlace(_ p: ReadingPlace) {
        guard let s = scroller, s.documentView != nil else { return }
        setTop(p.line < 0 ? depthRange(s).top : p.line, x: p.x - middleAcross(s))
    }
    func middleAcross(_ s: NSScrollView) -> CGFloat {
        let ins = pageInsets(s)
        return ins.left + (wholeWidth(s) - ins.left - ins.right) / 2
    }
    /// The scroll view's width in the page's points: the clip's width with a trackpad's scroller, wider by a mouse's
    /// scroller's strip, which the right inset holds (Reader.noInset).
    func wholeWidth(_ s: NSScrollView) -> CGFloat { s.frame.width / max(0.01, s.magnification) }
    /// The least and most depth of the window's top edge: the first page's top under the top inset, the last page's
    /// foot over the bottom one.
    func depthRange(_ s: NSScrollView) -> (top: CGFloat, end: CGFloat) {
        guard let doc = s.documentView else { return (0, 0) }
        let ins = pageInsets(s)
        return (-ins.top, max(-ins.top, doc.frame.height - s.contentView.bounds.height + ins.bottom))
    }
    /// The window's top edge at depth `d`, kept in the range.
    func setTop(_ d: CGFloat, x: CGFloat? = nil) {
        guard let s = scroller else { return }
        let r = depthRange(s)
        setOrigin(s.origin(x: x ?? s.contentView.bounds.origin.x, topDepth: min(max(r.top, d), r.end)))
    }
    /// In the page's points, down for positive.
    func scrollBy(_ dy: CGFloat) {
        guard let s = scroller else { return }
        endGlide(finish: true)
        setTop(s.topDepth + dy)
    }
    /// d, u and the space bar glide in 0.2 s, as the eye loses its line when the text jumps; a step under `cutBelow` of
    /// the window is cut, as Preview's arrow keys, which keeps every picture sharp. gg, G and jumps arrive at once, as
    /// vim's.
    func glideBy(_ dy: CGFloat, in duration: CFTimeInterval? = 0.2, held: Bool = false) {
        guard let s = scroller else { return }
        let r = depthRange(s), heading = glide?.to ?? s.contentView.bounds.origin
        glide(to: s.origin(x: heading.x, topDepth: min(max(r.top, s.topDepth(at: heading) + dy), r.end)), in: duration, held: held, step: abs(dy))
    }
    func glideSideways(_ dx: CGFloat, in duration: CFTimeInterval? = nil, held: Bool = false) {
        guard let s = scroller, let doc = s.documentView else { return }
        let ins = pageInsets(s), heading = glide?.to ?? s.contentView.bounds.origin
        let x = min(max(-ins.left, heading.x + dx), max(-ins.left, doc.frame.width - wholeWidth(s) + ins.right))
        glide(to: NSPoint(x: x, y: heading.y), in: duration, held: held, step: abs(dx))
    }
    /// d's speed on the screen, points a second: half a window of about 1000 in its 0.2 s.
    static let glideSpeed: CGFloat = 2500
    static let cutBelow: CGFloat = 0.2
    private func glide(to: NSPoint, in duration: CFTimeInterval?, held: Bool, step: CGFloat) {
        guard let s = scroller else { return }
        let clip = s.contentView, at = clip.bounds.origin
        guard abs(to.x - at.x) > 0.5 || abs(to.y - at.y) > 0.5 else { return }
        // the scroll is in the page's points; the screen's are the clip's frame to its bounds
        let scale = clip.frame.height / max(1, clip.bounds.height)
        if duration == nil, step * scale < Self.cutBelow * clip.frame.height {
            endGlide()
            setOrigin(to); return
        }
        let onScreen = hypot(to.x - at.x, to.y - at.y) * scale
        let time = held ? NSEvent.keyRepeatInterval * 1.2 : duration ?? min(0.2, onScreen / Self.glideSpeed)
        glide = (at, to, CACurrentMediaTime(), time, held, at)
        if glideLink == nil { let l = displayLink(target: self, selector: #selector(glideStep(_:))); l.add(to: .main, forMode: .common); glideLink = l }
    }
    private var glide: (from: NSPoint, to: NSPoint, start: CFTimeInterval, duration: CFTimeInterval, steady: Bool, set: NSPoint)?
    private var glideLink: CADisplayLink?
    @objc private func glideStep(_ link: CADisplayLink) {
        guard let g = glide, let s = scroller else { endGlide(); return }
        let now = s.contentView.bounds.origin
        guard abs(now.x - g.set.x) < 0.5, abs(now.y - g.set.y) < 0.5 else { endGlide(); return }
        let t = min(1, (CACurrentMediaTime() - g.start) / g.duration), eased = g.steady ? t : 1 - pow(1 - t, 3)
        setOrigin(NSPoint(x: g.from.x + (g.to.x - g.from.x) * eased, y: g.from.y + (g.to.y - g.from.y) * eased))
        glide?.set = s.contentView.bounds.origin
        if t >= 1 { endGlide() }
    }
    /// The glide ended where it is; `finish`: at where it was heading, as a step goes on from there.
    func endGlide(finish: Bool = false) {
        if finish, let g = glide { setOrigin(g.to) }
        glide = nil; glideLink?.invalidate(); glideLink = nil
    }
    /// By moving the scroll itself: PDFKit's go(to:) scrolls in its own animated way, which the keys then fight.
    func reveal(_ rect: CGRect, on page: PDFPage) {
        guard let s = scroller, let doc = s.documentView else { return }
        layoutDocumentView()
        let inDoc = doc.convert(convert(rect, from: page), from: self), clip = s.contentView.bounds
        setTop(s.depths(of: inDoc).top - clip.height / 3, x: inDoc.width < clip.width ? clip.origin.x : max(0, inDoc.minX - 40))
    }
    func inView(_ rect: CGRect, on page: PDFPage) -> Bool {
        guard let s = scroller, let doc = s.documentView else { return false }
        layoutDocumentView()
        let inDoc = doc.convert(convert(rect, from: page), from: self), clip = s.contentView.bounds
        let m = s.depths(of: inDoc), seen = s.depths(of: clip)
        return m.top >= seen.top + pageInsets(s).top && m.foot <= seen.foot && inDoc.minX >= clip.minX && inDoc.maxX <= clip.maxX
    }
    func scrollToEnd(_ end: Bool) {
        guard let s = scroller else { return }
        let r = depthRange(s)
        setTop(end ? r.end : r.top)
    }
    var debugScroll: String {
        guard let s = scroller, let doc = s.documentView else { return "none" }
        return "inset \(Int(s.contentInsets.top)) x \(Int(s.contentView.bounds.origin.x)) origin \(Int(s.contentView.bounds.origin.y)) clip \(Int(s.contentView.bounds.height)) doc \(Int(doc.frame.height)) flipped \(doc.isFlipped) \(type(of: doc))"
    }
    var pageStep: CGFloat { (scroller?.contentView.bounds.height ?? bounds.height) }

   // ---------- the jump list, as vim's: Ctrl-o back to where a jump left, Ctrl-i forward again ----------
    var back: [ReadingPlace] = [], forward: [ReadingPlace] = []
    var origin: NSPoint? { scroller?.contentView.bounds.origin }
    /// Through the clip view's constrainBoundsRect, which keeps the scroll inside the pages' ends and centres pages
    /// narrower than the window, as Skim moves its own.
    func setOrigin(_ o: NSPoint) {
        guard let s = scroller else { return }
        let clip = s.contentView
        clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: o, size: clip.bounds.size)).origin); s.reflectScrolledClipView(clip)
    }
    /// True for the rest of the turn a jump is made in: the moves it makes are the place to keep, a resize pending or not.
    private(set) var jumping = false
    func willJump() { if !jumping { jumping = true; DispatchQueue.main.async { [weak self] in self?.jumping = false } } }
    func markJump(from place: ReadingPlace? = nil) {
        willJump()
        guard let o = place ?? readingPlace else { return }
        if let last = back.last, abs(last.line - o.line) < 1, abs(last.x - o.x) < 1 { return }
        back.append(o); if back.count > 100 { back.removeFirst() }
        forward.removeAll()
    }
    func jump(back goingBack: Bool) {
        guard let here = readingPlace else { return }
        if goingBack { guard let to = back.popLast() else { NSSound.beep(); return }; forward.append(here); setReadingPlace(to); onBack?() }
        else { guard let to = forward.popLast() else { NSSound.beep(); return }; back.append(here); setReadingPlace(to) }
    }
    /// With the page the link left.
    var onLinkJump: ((Int) -> Void)?
    var onBack: (() -> Void)?
    private var fromLink = false
    /// PDFKit follows a clicked link by a way of its own, not through go(to:), so the jump is told from what happened.
    private var press: (place: ReadingPlace, page: Int, target: PDFPage)?
    /// Again a turn later: PDFKit may follow the link after the release is handled.
    private func pressEnded(last: Bool) {
        guard let p = press else { return }
        if let now = readingPlace, abs(now.line - p.place.line) > 1 || abs(now.x - p.place.x) > 1,
           let doc = document, let shown = shownPage?.0, shown == doc.index(for: p.target) + 1 {
            press = nil
            markJump(from: p.place)
            onLinkJump?(p.page)
        } else if last { press = nil }
    }
    private func clickOver() {
        pressEnded(last: false)
        DispatchQueue.main.async { [weak self] in self?.pressEnded(last: true) }
    }
    override func go(to destination: PDFDestination) {
        let wasLink = fromLink, left = shownPage?.0
        fromLink = false
        markJump(); super.go(to: destination)
        if wasLink, let left { onLinkJump?(left) }
    }
    override func go(to page: PDFPage) { markJump(); super.go(to: page) }

    var shownPage: (Int, Int)? {
        guard let s = scroller, let doc = s.documentView, let d = document, d.pageCount > 0 else { return nil }
        let c = s.contentView.bounds
        let mid = convert(NSPoint(x: c.midX, y: c.midY), from: doc)
        guard let p = page(for: mid, nearest: true) else { return nil }
        return (d.index(for: p) + 1, d.pageCount)
    }

    /// Chrome's zoom levels (third_party/blink/common/page/page_zoom.cc, kPresetBrowserZoomFactors), on past its 500%
    /// to 2000%, Skim's ceiling.
    static let zoomLevels: [CGFloat] = [0.25, 1 / 3, 0.5, 2 / 3, 0.75, 0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2, 2.5, 3, 4, 5,
                                        6, 8, 10, 12, 16, 20]
    /// The next level, one within 5% passed over, as Chrome's PDF viewer's zoomIn.
    func zoom(in bigger: Bool) {
        let now = zoomTarget ?? scaleFactor
        let fit = autoScales ? scaleFactor : scaleFactorForSizeToFit
        let levels = (ProofView.zoomLevels.filter { max($0, fit) / min($0, fit) > 1.05 } + [fit]).sorted()
        let next = bigger ? levels.first { $0 > now * 1.05 } ?? levels.last! : levels.last { $0 < now / 1.05 } ?? levels.first!
        if next == fit { fitWidth() } else { zoomEased(to: next) }
    }
    /// 0.2 s easing out, as Preview's Zoom In (its binary has animateZoomFrom:to:withDuration: on the scroll view's
    /// magnification): the magnification set through its animator, which PDFKit's scale follows with its pages sharp.
    /// PDFKit sends no scale change for it.
    func zoomEased(to target: CGFloat, around point: NSPoint? = nil, then: (() -> Void)? = nil) {
        let t = min(max(target, ProofView.zoomLevels.first!), ProofView.zoomLevels.last!)
        guard let s = scroller, window != nil else { autoScales = false; scaleFactor = t; then?(); return }
        autoScales = false
        zoomTarget = t
        onZoom?(t)
        let clip = s.contentView.bounds, centre = point ?? NSPoint(x: clip.midX, y: clip.midY)   // the clip's bounds are the document's points
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = 0.2 * MarkBar.slow
            c.timingFunction = CAMediaTimingFunction(name: .easeOut)
            s.animator().setMagnification(t, centeredAt: centre)
        }, completionHandler: { [weak self] in
            guard let self, self.zoomTarget == t else { return }
            self.zoomTarget = nil
            /* the animation sizes the clip's bounds for the frame it had at the start: a mouse's horizontal scroller,
               shown on the way when the page outgrows the window, shortens the frame and left the page 2% flatter */
            let c = s.contentView, fit = NSSize(width: c.frame.width / s.magnification, height: c.frame.height / s.magnification)
            if abs(c.bounds.width - fit.width) > 0.01 || abs(c.bounds.height - fit.height) > 0.01 { c.setBoundsSize(fit); s.reflectScrolledClipView(c) }
            then?()
        })
    }
    private(set) var zoomTarget: CGFloat?
    var onZoom: ((CGFloat) -> Void)?
    func fitWidth() {
        guard !autoScales || zoomTarget != nil else { return }
        zoomEased(to: scaleFactorForSizeToFit) { [weak self] in self?.autoScales = true }
    }

   // ---------- the right-click menu: PDFKit's own, and the page's most used ----------
    var onFitWidth: (() -> Void)?
    /// The View menu sends these, and the responder chain finds the page first; PDFKit's right-click menu and its
    /// Opt+Cmd shortcuts send them too.
    override func zoomIn(_ sender: Any?) { zoom(in: true) }
    override func zoomOut(_ sender: Any?) { zoom(in: false) }
    @objc func menuActualSize() { zoomEased(to: 1) }
    override func menu(for e: NSEvent) -> NSMenu? {
        let m = super.menu(for: e) ?? NSMenu()
        // PDFKit's Actual Size and Automatically Resize (private actions) pointed at Proof's eased ones, its four
        // layouts taken out: the pages are one continuous column
        for it in m.items {
            switch it.action.map(NSStringFromSelector) {
            case "_setActualSize:": it.target = self; it.action = #selector(menuActualSize)
            case "_setAutoSize:": it.target = self; it.action = #selector(menuFitWidth)
            case "_setSinglePage:", "_setSinglePageScrolling:", "_setDoublePage:", "_setDoublePageScrolling:": m.removeItem(it)
            default: break
            }
        }
        for (i, it) in m.items.enumerated().reversed() where it.isSeparatorItem && (i == 0 || m.items[i - 1].isSeparatorItem) { m.removeItem(it) }
        m.addItem(.separator())
        for (title, action) in [(String(localized: "Table of Contents"), #selector(menuContents)), (String(localized: "Thumbnails"), #selector(menuPages))] as [(String, Selector)] {
            let it = NSMenuItem(title: title, action: action, keyEquivalent: ""); it.target = self; m.addItem(it)
        }
        m.addItem(.separator())
        for (title, action) in [(String(localized: "Fit Width"), #selector(menuFitWidth)), (String(localized: "Whole Page"), #selector(menuWholePage)), (String(localized: "Dark Page"), #selector(menuDark))] as [(String, Selector)] {
            let it = NSMenuItem(title: title, action: action, keyEquivalent: ""); it.target = self; m.addItem(it)
        }
        return m
    }
    @objc func menuContents() { onContents?() }
    @objc func menuPages() { onPages?() }
    @objc func menuFitWidth() { fitWidth() }
    @objc func menuWholePage() { wholePage() }
    @objc func menuDark() { onInvert?() }

    func goToPage(_ n: Int, markingJump: Bool = true) {
        guard let d = document, d.pageCount > 0, let page = d.page(at: min(max(n, 1), d.pageCount) - 1), let s = scroller, let doc = s.documentView else { return }
        if markingJump { markJump() }
        layoutDocumentView()
        let r = doc.convert(convert(page.bounds(for: .mediaBox), from: page), from: self)
        setReadingPlace(ReadingPlace(x: readingPlace?.x ?? 0, line: s.depths(of: r).top))
    }

    func wholePage() {
        guard let (n, _) = shownPage, let page = document?.page(at: n - 1) else { return }
        let size = page.bounds(for: .mediaBox).size
        let target = min(bounds.width / size.width, (bounds.height - 6) / size.height)
        let mid: NSPoint? = scroller?.documentView.map { doc in let r = doc.convert(convert(page.bounds(for: .mediaBox), from: page), from: self); return NSPoint(x: r.midX, y: r.midY) }
        zoomEased(to: target, around: mid) { [weak self] in
            guard let self, let s = self.scroller, let doc = s.documentView else { return }
            self.layoutDocumentView()
            let r = doc.convert(self.convert(page.bounds(for: .mediaBox), from: page), from: self)
            self.setTop(s.depths(of: r).top)
        }
    }

    /// PDFView zooms Cmd+= and Cmd+- itself, instantly, when no menu takes them first.
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard window?.firstResponder === self, e.modifierFlags.intersection([.command, .control, .option]) == .command,
              let k = e.charactersIgnoringModifiers else { return super.performKeyEquivalent(with: e) }
        switch k {
        case "=", "+": zoom(in: true); return true
        case "-": zoom(in: false); return true
        case "0": fitWidth(); return true
        // Cmd+Delete on a picked mark deletes it here, before any menu: in Capsule Papers the key is Move to Trash, the paper's
        case "\u{7f}", "\u{8}": return onPickKey?(e) == true || super.performKeyEquivalent(with: e)
        default: return super.performKeyEquivalent(with: e)
        }
    }
    override func keyDown(with e: NSEvent) {
        onPointer?(nil)
        if onPickKey?(e) == true { return }
        let mods = e.modifierFlags.intersection([.command, .control, .option])
        if VimKeys.on, mods == .control, let k = e.charactersIgnoringModifiers, k == "o" || k == "i" { pendingG = false; jump(back: k == "o"); return }
        guard mods.isEmpty, let k = e.charactersIgnoringModifiers else { pendingG = false; count = ""; super.keyDown(with: e); return }
        if !VimKeys.on, k != " ", k != "\u{1b}" { pendingG = false; count = ""; super.keyDown(with: e); return }
        if let c = k.first, k.count == 1, c.isNumber, c != "0" || !count.isEmpty { count.append(c); pendingG = false; return }
        let n = Int(count); count = ""
        if k == "g" {
            if pendingG { pendingG = false; if let n { goToPage(n) } else { markJump(); scrollToEnd(false) } }
            else { pendingG = true; if let n { count = String(n) } }
            return
        }
        pendingG = false
        if k == "G", let n { goToPage(n); return }
        switch k {
        case "h": glideSideways(-60, held: e.isARepeat)
        case "l": glideSideways(60, held: e.isARepeat)
        case "j": glideBy(60, in: nil, held: e.isARepeat)
        case "k": glideBy(-60, in: nil, held: e.isARepeat)
        case "d": glideBy(pageStep / 2)
        case "u": glideBy(-pageStep / 2)
        case " ": glideBy(e.modifierFlags.contains(.shift) ? -pageStep * 0.9 : pageStep * 0.9)
        case "G": markJump(); scrollToEnd(true)
        case "+", "=": zoom(in: true)
        case "-": zoom(in: false)
        case "0": fitWidth()
        case "z": wholePage()
        case "t": onContents?()
        case "T": onPages?()
        case "/": onSearchKey?()
        case "n": step(1)
        case "N": step(-1)
        case "i": onInvert?()
        case "\u{1b}":
            if tool != nil { onEsc?(true) }
            else if onSearchEsc?() == true {}
            else { let had = !matches.isEmpty || currentSelection != nil; clearSearch(); if !had { onEsc?(false) } }
        default: super.keyDown(with: e)
        }
    }

    func clearSearch() {
        highlightedSelections = nil; matches = []; matchesOn = [:]; pageMarks = [:]; marked = []
        setCurrentSelection(nil, animate: false)
    }
    func addMatches(_ found: [PDFSelection]) {
        guard let doc = document else { return }
        var shownHit = false
        for m in found {
            let n = m.pages.first.map { doc.index(for: $0) } ?? 0
            matchesOn[n, default: []].append(matches.count); matches.append(m)
            pageMarks[n] = nil
            if marked.contains(n) { shownHit = true }
        }
        refreshMarks(force: shownHit || marked.isEmpty)
    }
    func refreshMarks(force: Bool = false) {
        guard !matches.isEmpty, let doc = document else { return }
        let shown = visiblePages.map { doc.index(for: $0) }
        guard let lo = shown.min(), let hi = shown.max() else { return }
        let pages = Array(max(0, lo - 1)...min(doc.pageCount - 1, hi + 1))
        guard force || pages != marked else { return }
        marked = pages
        var marks: [PDFSelection] = []
        for n in pages {
            if pageMarks[n] == nil, let on = matchesOn[n] {
                let s = PDFSelection(document: doc)
                for i in on { s.add(matches[i]) }   // a selection of its own: a match added to it, never changed itself
                s.color = Look.mark
                pageMarks[n] = s
            }
            if let s = pageMarks[n] { marks.append(s) }
        }
        highlightedSelections = marks.isEmpty ? nil : marks
    }

    func step(_ by: Int) {
        guard !matches.isEmpty else { return }
        matchAt = (matchAt + by + matches.count) % matches.count
        let m = matches[matchAt]
        markJump()
        selectingMatch = true
        setCurrentSelection(m, animate: false)
        if let page = m.pages.first { reveal(m.bounds(for: page), on: page) }
        onStep?()
    }

    /// The accessibility tree does not hold the PDF's links.
    func linkTargets() -> [Hints.Target] {
        guard let w = window else { return [] }
        var out: [Hints.Target] = []
        for page in visiblePages {
            for a in page.annotations where a.type?.contains("Link") == true {
                let r = convert(a.bounds, from: page)
                guard r.width > 1, r.height > 1, visibleRect.intersects(r) else { continue }
                let to = (a.destination ?? (a.action as? PDFActionGoTo)?.destination)?.page.flatMap { document?.index(for: $0) }.map { "page \($0 + 1)" } ?? "web"
                out.append(Hints.Target(frame: w.convertToScreen(convert(r, to: nil)), kind: .link, name: "link to " + to) { [weak self] _ in self?.follow(a) })
            }
        }
        return out
    }
    func followLink(to d: PDFDestination) { fromLink = true; go(to: d) }
    func follow(_ a: PDFAnnotation) {
        if let d = a.destination ?? (a.action as? PDFActionGoTo)?.destination { followLink(to: d) }
        else if let u = a.url ?? (a.action as? PDFActionURL)?.url { NSWorkspace.shared.open(u) }
    }

    /// First on a press with no tool: true when it was taken.
    var onPickDown: ((NSEvent) -> Bool)?
    /// First on a key while one is picked: true when it was taken.
    var onPickKey: ((NSEvent) -> Bool)?
    /// The reader whose press PDFKit is following, and what waits for that press to end (PageHost).
    static private(set) weak var pressed: ProofView?
    private static var afterPress: [() -> Void] = []
    static func whenPressEnds(_ f: @escaping () -> Void) { afterPress.append(f) }
    override func mouseDown(with e: NSEvent) {
        onHover?(nil)
        if !e.modifierFlags.contains(.option) { onPlainDown?() }
        // picking first, with any tool; the pen's only the picked one, as handwriting crosses earlier marks
        if e.modifierFlags.intersection([.command, .option, .control]).isEmpty, onPickDown?(e) == true { return }
        if tool == nil, e.modifierFlags.intersection([.command, .option, .shift, .control]).isEmpty, e.clickCount == 1,
           onPress?(convert(e.locationInWindow, from: nil)) == true { return }
        onPointer?(nil)
        selectingMatch = false
        if tool != nil, !e.modifierFlags.contains(.command) { window?.makeFirstResponder(self); onToolDown?(e); return }
        if e.modifierFlags.contains(.option), onAreaDown?(e) == true { return }
        if e.modifierFlags.contains(.command) {
            let p = convert(e.locationInWindow, from: nil)
            if let page = page(for: p, nearest: true), let doc = document {
                let at = convert(p, to: page), h = page.bounds(for: .mediaBox).height
                onBackward?(doc.index(for: page) + 1, CGPoint(x: at.x, y: h - at.y))
            }
            return
        }
        upHandled = false
        let at = convert(e.locationInWindow, from: nil)
        if let page = page(for: at, nearest: false), let a = page.annotation(at: convert(at, to: page)), a.type == "Link",
           let target = (a.destination ?? (a.action as? PDFActionGoTo)?.destination)?.page, let o = readingPlace, let shown = shownPage?.0 {
            press = (o, shown, target)
        } else { press = nil }
        ProofView.pressed = self
        super.mouseDown(with: e)
        ProofView.pressed = nil
        defer { let after = ProofView.afterPress; ProofView.afterPress = []; after.forEach { $0() } }
        // where the mouse was let go (PDFKit's tracking leaves its release as the current event), for the bar's end
        let up = NSApp.currentEvent.flatMap { $0.type == .leftMouseUp ? $0 : nil } ?? e
        letGo = (convert(up.locationInWindow, from: nil), ProcessInfo.processInfo.systemUptime)
        if NSEvent.pressedMouseButtons == 0 { clickOver() }   // PDFKit may have taken the release in its own tracking
        // PDFKit may follow the drag itself and take the mouse's release with it: the release handled here then
        if !upHandled, NSEvent.pressedMouseButtons == 0 { released(e) }
    }
    var onMarkCursor: ((NSPoint) -> NSCursor?)?
    private func markCursor(_ e: NSEvent) -> Bool {
        guard let c = onMarkCursor?(convert(e.locationInWindow, from: nil)) else { return false }
        c.set(); return true
    }
    /// The pointer over a view that is not the reader's (the host's column and its edge, a bar), which the tracking
    /// areas still tell the moves under: as out of the view, or PDFKit sets its cursor over that view's.
    private func overHost(_ e: NSEvent) -> Bool {
        guard let reader = superview, let hit = window?.contentView?.hitTest(e.locationInWindow) else { return false }
        return !hit.isDescendant(of: reader)
    }
    override func mouseMoved(with e: NSEvent) {
        if overHost(e) { onPointerLeft?(); onHover?(nil); return }
        onHover?(e.locationInWindow)
        if let tool { if !markCursor(e) { tool.cursor.set() }; onPointer?(nil); return }
        super.mouseMoved(with: e)   // PDFKit's own cursor first, then the mark's over it
        onPointer?(markCursor(e) ? nil : convert(e.locationInWindow, from: nil))
    }
    override func cursorUpdate(with e: NSEvent) {
        if markCursor(e) { return }
        if let tool { tool.cursor.set() } else { super.cursorUpdate(with: e) }
    }
    var onRelease: ((NSEvent, NSPoint) -> Void)?
    /// In this view's points.
    var letGo: (at: NSPoint, time: TimeInterval)?
    var pointer: NSPoint? { letGo.flatMap { ProcessInfo.processInfo.systemUptime - $0.time < 2 ? $0.at : nil } }
    private var upHandled = true
    override func mouseUp(with e: NSEvent) {
        letGo = (convert(e.locationInWindow, from: nil), ProcessInfo.processInfo.systemUptime)
        super.mouseUp(with: e); clickOver(); released(e)
    }
    private func released(_ e: NSEvent) { guard !upHandled else { return }; upHandled = true; onRelease?(e, convert(e.locationInWindow, from: nil)) }
}

// ---------- the contents: the PDF's own outline (hyperref's sections), in the Mac's sidebar ----------

/// On unless turned off; off, the page keeps Space and Esc and the rest is PDFKit's and the menus'.
enum VimKeys { static var on: Bool { UserDefaults.standard.object(forKey: "vimKeys") as? Bool ?? true } }

final class ContentsList: NSOutlineView {
    var onEnter: ((PDFOutline) -> Void)?
    var onLeave: (() -> Void)?
    var onToggle: (() -> Void)?
    override func keyDown(with e: NSEvent) {
        let mods = e.modifierFlags.intersection([.command, .control, .option])
        guard mods.isEmpty, let k = e.charactersIgnoringModifiers, VimKeys.on || k == "\r" || k == "\u{1b}" else { super.keyDown(with: e); return }
        switch k {
        case "j": selectRow(min(numberOfRows - 1, selectedRow + 1))
        case "k": selectRow(max(0, selectedRow - 1))
        case "l": if let o = item(atRow: selectedRow) { expandItem(o) }
        case "h": if let o = item(atRow: selectedRow) { if isItemExpanded(o) { collapseItem(o) } else if let p = parent(forItem: o) { selectRow(row(forItem: p)) } }
        case "\r": if let o = item(atRow: selectedRow) as? PDFOutline { onEnter?(o) }
        case "\u{1b}": onLeave?()
        case "t": onToggle?()
        default: super.keyDown(with: e)
        }
    }
    func selectRow(_ r: Int) { guard r >= 0 else { return }; selectRowIndexes([r], byExtendingSelection: false); scrollRowToVisible(r) }
}

enum Pane: Int {
    case contents = 0, pages = 1, marks = 2, results = 3, chat = 4
    /* the user's choice: thumbnails first, since every PDF has pages and many have no outline */
    static let first = Pane.pages
    static var remembered: Pane { (UserDefaults.standard.object(forKey: "pane") as? Int).flatMap(Pane.init) ?? first }
}

/// As Preview's, drawn by Proof: PDFKit's thumbnail view's highlight follows only PDFKit's own navigation.
final class Pages: NSTableView, NSTableViewDataSource, NSTableViewDelegate {
    weak var document: PDFDocument? { didSet { forget(); reloadData() } }
    var onPick: ((Int) -> Void)?
    var onEnter: ((Int) -> Void)?
    var onLeave: (() -> Void)?
    var onToggle: (() -> Void)?
    private var pictures: [Int: NSImage] = [:]
    private var asked: Set<Int> = []
    private var turn = 0
    private let painter = PagePainter()
    private var quiet = false
    var width: CGFloat = 160 {
        didSet {
            if perRow > 1 { for c in tableColumns where abs(c.width - (width + 4)) > 0.5 { c.width = width + 4 } }   /* the picture's 2 each side */
            if abs(width - oldValue) > 1 { forget(); reloadData() }
        }
    }
    private func forget() { pictures = [:]; asked = []; turn += 1; painter.forget() }
    /// Papers' panes: pages side by side when the list is wide (Contents.fitPages)
    var columns = false
    /// pages a row, each a column; the current page's column on its row's pill (GlassRowView.chosenColumn)
    var perRow = 1 {
        didSet {
            guard perRow != oldValue else { return }
            while tableColumns.count > perRow, let c = tableColumns.last { removeTableColumn(c) }
            while tableColumns.count < perRow {
                let c = NSTableColumn(identifier: .init("page\(tableColumns.count)")); c.resizingMask = .autoresizingMask; addTableColumn(c)
            }
            intercellSpacing = NSSize(width: perRow > 1 ? 12 : 0, height: 6)
            columnAutoresizingStyle = perRow > 1 ? .noColumnAutoresizing : .uniformColumnAutoresizingStyle
            reloadData()
            if current >= 0 { let p = current; current = -1; mark(p + 1) }
        }
    }
    private var current = -1
    private var count: Int { document?.pageCount ?? 0 }
    private func page(_ row: Int, _ column: NSTableColumn?) -> Int? {
        let c = column.flatMap { tableColumns.firstIndex(of: $0) } ?? 0, p = row * perRow + c
        return p < count ? p : nil
    }

    func setUp() {
        let column = NSTableColumn(identifier: .init("page")); column.resizingMask = .autoresizingMask
        addTableColumn(column)
        headerView = nil
        style = .sourceList
        selectionHighlightStyle = .none
        intercellSpacing = NSSize(width: 0, height: 6)
        dataSource = self; delegate = self
        target = self; action = #selector(clicked)
    }
    private var pageAspect: CGFloat { let b = document?.page(at: 0)?.bounds(for: .mediaBox).size ?? NSSize(width: 612, height: 792); return b.height / max(b.width, 1) }
    func numberOfRows(in t: NSTableView) -> Int { (count + perRow - 1) / perRow }
    func tableView(_ t: NSTableView, rowViewForRow r: Int) -> NSTableRowView? {
        let v = GlassRowView()
        if perRow > 1, current >= 0, current / perRow == r { v.chosenColumn = current % perRow }
        return v
    }
    /* 6 above the picture, 4 to its number, the number 14, 4 below (a row's height here is its cell's, as measured) */
    func tableView(_ t: NSTableView, heightOfRow r: Int) -> CGFloat { width * pageAspect + 28 }
    func tableView(_ t: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let r = page(row, column) else { return nil }
        let id = NSUserInterfaceItemIdentifier("page")
        let cell = t.makeView(withIdentifier: id, owner: nil) as? NSTableCellView ?? {
            let c = NSTableCellView(); c.identifier = id
            let img = NSImageView(); img.imageScaling = .scaleProportionallyUpOrDown; img.translatesAutoresizingMaskIntoConstraints = false
            img.wantsLayer = true; img.layer?.shadowOpacity = 0.25; img.layer?.shadowRadius = 2; img.layer?.shadowOffset = NSSize(width: 0, height: -1)
            let n = NSTextField(labelWithString: ""); n.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular); n.textColor = .secondaryLabelColor
            n.translatesAutoresizingMaskIntoConstraints = false
            c.addSubview(img); c.addSubview(n); c.imageView = img; c.textField = n
            NSLayoutConstraint.activate([
                img.topAnchor.constraint(equalTo: c.topAnchor, constant: 6), img.centerXAnchor.constraint(equalTo: c.centerXAnchor),
                img.widthAnchor.constraint(equalTo: c.widthAnchor, constant: -4), img.bottomAnchor.constraint(equalTo: n.topAnchor, constant: -4),
                n.centerXAnchor.constraint(equalTo: c.centerXAnchor), n.bottomAnchor.constraint(equalTo: c.bottomAnchor, constant: -4)
            ])
            return c
        }()
        cell.textField?.stringValue = "\(r + 1)"
        cell.imageView?.image = picture(r)
        return cell
    }
    /* drawn off the main thread, the row filled in once drawn: drawn here, a tab's opening held the main thread for the
       pictures of every row in view */
    private func picture(_ r: Int) -> NSImage? {
        if let p = pictures[r] { return p }
        guard let page = document?.page(at: r) else { return nil }
        let scale = window?.backingScaleFactor ?? 2, size = NSSize(width: width, height: width * pageAspect)
        let corner = PageCorners.radius * width / max(page.bounds(for: .mediaBox).width, 1)
        guard let url = document?.documentURL else {
            let img = Self.picture(page, size: size, scale: scale, corner: corner)
            pictures[r] = img
            return img
        }
        guard asked.insert(r).inserted else { return nil }
        let mine = turn
        painter.draw(url, page: r, rotation: page.rotation, size: size, scale: scale, corner: corner) { [weak self] img in
            guard let self, self.turn == mine, let img else { return }
            self.pictures[r] = img
            if r < self.count { self.reloadData(forRowIndexes: [r / self.perRow], columnIndexes: [r % self.perRow]) }
        }
        return nil
    }
    nonisolated static func picture(_ page: PDFPage, size: NSSize, scale: CGFloat, corner: CGFloat) -> NSImage {
        var img = page.thumbnail(of: NSSize(width: size.width * scale, height: size.height * scale), for: .mediaBox)
        img.size = size
        if corner > 0 { let flat = img; img = NSImage(size: flat.size, flipped: false) { rect in NSBezierPath(roundedRect: rect, xRadius: corner, yRadius: corner).addClip(); flat.draw(in: rect); return true } }
        return img
    }
    func mark(_ page: Int) {
        guard perRow > 1 else {
            let r = page - 1
            guard r >= 0, r < numberOfRows, r != selectedRow else { return }
            current = r
            quiet = true; selectRowIndexes([r], byExtendingSelection: false); scrollRowToVisible(r); quiet = false
            return
        }
        let p = page - 1
        guard p >= 0, p < count, p != current || selectedRow != p / perRow else { return }   /* a reload with the row count changed left none chosen */
        let was = current
        current = p
        let r = p / perRow
        if was >= 0, was / perRow != r, let v = rowView(atRow: was / perRow, makeIfNecessary: false) as? GlassRowView { v.chosenColumn = nil }
        if let v = rowView(atRow: r, makeIfNecessary: false) as? GlassRowView { v.chosenColumn = p % perRow }
        quiet = true; selectRowIndexes([r], byExtendingSelection: false); scrollRowToVisible(r); quiet = false
    }
    @objc func clicked() {
        guard !quiet, clickedRow >= 0 else { return }
        if perRow > 1 { if let p = page(clickedRow, clickedColumn >= 0 ? tableColumns[clickedColumn] : nil) { mark(p + 1); onPick?(p + 1) }; return }
        onPick?(clickedRow + 1)
    }
    func tableViewSelectionDidChange(_ n: Notification) { guard !quiet, perRow == 1, selectedRow >= 0 else { return }; onPick?(selectedRow + 1) }
    /* several to a row: the page is marked (mark), never a row chosen by a click */
    func tableView(_ t: NSTableView, shouldSelectRow r: Int) -> Bool { quiet || perRow == 1 }
    override func keyDown(with e: NSEvent) {
        let mods = e.modifierFlags.intersection([.command, .control, .option])
        guard mods.isEmpty, let k = e.charactersIgnoringModifiers, VimKeys.on || k == "\r" || k == "\u{1b}" else { super.keyDown(with: e); return }
        if perRow > 1, ["h", "j", "k", "l", "\r"].contains(k) {
            let p = switch k {
            case "j": current + perRow < count ? current + perRow : current
            case "k": current - perRow >= 0 ? current - perRow : current
            case "l": min(count - 1, current + 1)
            case "h": max(0, current - 1)
            default: current
            }
            if k == "\r" { if p >= 0 { onEnter?(p + 1) } } else { mark(p + 1); onPick?(p + 1) }
            return
        }
        switch k {
        case "j": let r = min(numberOfRows - 1, selectedRow + 1); selectRowIndexes([r], byExtendingSelection: false); scrollRowToVisible(r)
        case "k": let r = max(0, selectedRow - 1); selectRowIndexes([r], byExtendingSelection: false); scrollRowToVisible(r)
        case "\r": if selectedRow >= 0 { onEnter?(selectedRow + 1) }
        case "\u{1b}": onLeave?()
        case "T": onToggle?()
        default: super.keyDown(with: e)
        }
    }
}

/// The page list's pictures, drawn on a queue of its own from a copy of the document read from its file: a PDFDocument
/// is used on one thread at a time. The page's turn is the shown document's, which Proof may have turned.
final class PagePainter: @unchecked Sendable {
    private let queue = DispatchQueue(label: "proof.pages", qos: .userInitiated)
    private var copy: (url: URL, doc: PDFDocument)?   // the queue's alone
    func forget() { queue.async { self.copy = nil } }
    func draw(_ url: URL, page index: Int, rotation: Int, size: NSSize, scale: CGFloat, corner: CGFloat, done: @escaping @MainActor (NSImage?) -> Void) {
        queue.async {
            if self.copy?.url != url {
                let doc = PDFDocument(url: url)
                doc?.delegate = ProofAnnotations.shared
                self.copy = doc.map { (url, $0) }
            }
            var img: NSImage?
            if let page = self.copy?.doc.page(at: index) { page.rotation = rotation; img = Pages.picture(page, size: size, scale: scale, corner: corner) }
            nonisolated(unsafe) let made = img
            DispatchQueue.main.async { MainActor.assumeIsolated { done(made) } }
        }
    }
}

/// One of the reader's lists alone, filling it, with its own word when it is empty.
final class ListApart: NSView {
    let scroll: NSScrollView
    private let empty: NSTextField?
    var laidOut: (() -> Void)?
    var shown: (() -> Void)?
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { shown?() } }
    var emptyShown = false { didSet { empty?.isHidden = !emptyShown } }
    init(scroll: NSScrollView, empty word: String?) {
        self.scroll = scroll
        empty = word.map { NSTextField(labelWithString: $0) }
        super.init(frame: .zero)
        scroll.removeFromSuperview()
        scroll.translatesAutoresizingMaskIntoConstraints = true; scroll.autoresizingMask = [.width, .height]
        scroll.frame = bounds; scroll.isHidden = false
        addSubview(scroll)
        if let e = empty {
            e.textColor = .secondaryLabelColor; e.isHidden = true; e.translatesAutoresizingMaskIntoConstraints = false
            addSubview(e)
            NSLayoutConstraint.activate([e.centerXAnchor.constraint(equalTo: centerXAnchor), e.centerYAnchor.constraint(equalTo: centerYAnchor)])
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() { super.layout(); laidOut?() }
}

final class Contents: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate {
    let list = ContentsList()
    let pages = Pages()
    let marks = MarkList()
    let results = ResultList()
    private var pagesScroll: NSScrollView!, marksScroll: NSScrollView!, resultsScroll: NSScrollView!
    let empty = NSTextField(labelWithString: String(localized: "No Contents"))
    var seeking = false
    var top: PDFOutline?
    var onPick: ((PDFOutline) -> Void)?
    private(set) var mode: Pane = .first
    private var quiet = false
    private var listScroll: NSScrollView!

    func show(_ pane: Pane) {
        _ = view
        mode = pane
        listScroll.isHidden = pane != .contents
        pagesScroll.isHidden = pane != .pages
        marksScroll.isHidden = pane != .marks
        resultsScroll.isHidden = pane != .results
        for a in apart.values { a.scroll.isHidden = false }
        showEmpty()
        fitPages()
    }

    /* Papers' panes: a list in a card of its own, taken out of the lists' one view, which is then never shown */
    private var apart: [Pane: ListApart] = [:]
    /// a list apart come into a window: the reader marks where it is
    var apartShown: (() -> Void)?
    func shown(_ pane: Pane) -> Bool { apart[pane]?.window != nil }
    func apart(_ pane: Pane) -> NSView {
        _ = view
        if let a = apart[pane] { return a }
        let s: NSScrollView = pane == .contents ? listScroll : pane == .marks ? marksScroll : pane == .results ? resultsScroll : pagesScroll
        let a = ListApart(scroll: s, empty: pane == .contents ? String(localized: "No Contents") : pane == .marks ? String(localized: "No Highlights or Notes")
                          : pane == .results ? String(localized: "No Results") : nil)
        a.shown = { [weak self] in self?.apartShown?() }
        if pane == .pages { pages.columns = true; a.laidOut = { [weak self] in self?.fitPages() } }
        apart[pane] = a
        showEmpty()
        return a
    }
    func showEmpty() {
        guard isViewLoaded else { return }
        for (p, a) in apart {
            a.emptyShown = p == .contents ? (top?.numberOfChildren ?? 0) == 0 : p == .marks ? marks.marks == 0 : p == .results && results.count == 0 && !seeking
        }
        empty.stringValue = mode == .marks ? String(localized: "No Highlights or Notes") : mode == .results ? String(localized: "No Results") : String(localized: "No Contents")
        empty.isHidden = mode == .pages || mode == .chat || (mode == .contents ? (top?.numberOfChildren ?? 0) > 0 : mode == .results ? results.count > 0 || seeking : marks.marks > 0)
    }
    /// The row's width less the list's 16 and the picture's 2 each side: drawn 24 narrower, it is shrunk into a frame
    /// too tall.
    func fitPages() {
        let w = pagesScroll.contentView.bounds.width
        guard pages.columns else { pages.width = max(60, w - 36); return }
        /* as many as fit, each picture at least 140 wide: the row's 16 each side, 12 between, the picture's 2 each side */
        let n = max(1, Int((w - 20) / 156))
        pages.perRow = n
        pages.width = max(60, (w - 32 - 12 * CGFloat(n - 1)) / CGFloat(n) - 4)
    }
    /// The lists run up under the toolbar, as Preview's sidebar, unless the system has set an inset itself.
    override func viewDidLayout() {
        super.viewDidLayout(); fitPages()
        let top = view.safeAreaInsets.top
        for s in [listScroll, pagesScroll, marksScroll, resultsScroll].compactMap({ $0 }) where s.contentInsets.top < 1 && top > 0 {
            s.automaticallyAdjustsContentInsets = false
            s.contentInsets = NSEdgeInsets(top: top, left: 0, bottom: 0, right: 0)
        }
    }
    var insets: String { "\(Int(listScroll?.contentInsets.top ?? -1))/\(Int(pagesScroll?.contentInsets.top ?? -1)) safe \(Int(view.safeAreaInsets.top))" }

    override func loadView() {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let column = NSTableColumn(identifier: .init("title")); column.resizingMask = .autoresizingMask
        list.addTableColumn(column); list.outlineTableColumn = column
        list.headerView = nil
        list.style = .sourceList
        list.selectionHighlightStyle = .none
        list.rowSizeStyle = .custom; list.rowHeight = 30; list.intercellSpacing = NSSize(width: 0, height: 2)
        list.usesAutomaticRowHeights = true
        list.dataSource = self; list.delegate = self
        list.target = self; list.action = #selector(clicked)
        scroll.documentView = list
        empty.textColor = .secondaryLabelColor; empty.translatesAutoresizingMaskIntoConstraints = false; empty.isHidden = true
        listScroll = scroll

        pages.setUp()
        let ps = NSScrollView()
        ps.hasVerticalScroller = true; ps.autohidesScrollers = true; ps.drawsBackground = false
        ps.translatesAutoresizingMaskIntoConstraints = false; ps.documentView = pages; ps.isHidden = true
        pagesScroll = ps

        marks.setUp()
        let ms = NSScrollView()
        ms.hasVerticalScroller = true; ms.autohidesScrollers = true; ms.drawsBackground = false
        ms.translatesAutoresizingMaskIntoConstraints = false; ms.documentView = marks; ms.isHidden = true
        marksScroll = ms

        results.setUp()
        let rs = NSScrollView()
        rs.hasVerticalScroller = true; rs.autohidesScrollers = true; rs.drawsBackground = false
        rs.translatesAutoresizingMaskIntoConstraints = false; rs.documentView = results; rs.isHidden = true
        resultsScroll = rs

        let v = NSView()
        v.addSubview(scroll); v.addSubview(ps); v.addSubview(ms); v.addSubview(rs); v.addSubview(empty)
        NSLayoutConstraint.activate([
            rs.topAnchor.constraint(equalTo: v.topAnchor), rs.bottomAnchor.constraint(equalTo: v.bottomAnchor),
            rs.leadingAnchor.constraint(equalTo: v.leadingAnchor), rs.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            ms.topAnchor.constraint(equalTo: v.topAnchor), ms.bottomAnchor.constraint(equalTo: v.bottomAnchor),
            ms.leadingAnchor.constraint(equalTo: v.leadingAnchor), ms.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: v.topAnchor), scroll.bottomAnchor.constraint(equalTo: v.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: v.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            ps.topAnchor.constraint(equalTo: v.topAnchor), ps.bottomAnchor.constraint(equalTo: v.bottomAnchor),
            ps.leadingAnchor.constraint(equalTo: v.leadingAnchor), ps.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            empty.centerXAnchor.constraint(equalTo: v.centerXAnchor)
        ])
        /* in Papers, in the middle as its panel's "No Note" */
        empty.centerYAnchor.constraint(equalTo: v.centerYAnchor).isActive = true
        view = v
    }

    func show(_ root: PDFOutline?) {
        _ = view
        var open = Set<String>()
        for r in 0..<list.numberOfRows { if let o = list.item(atRow: r) as? PDFOutline, list.isItemExpanded(o) { open.insert(path(o)) } }
        top = root
        list.reloadData()
        func reopen(_ o: PDFOutline) { for i in 0..<o.numberOfChildren { if let c = o.child(at: i) { if open.contains(path(c)) || o.isOpen && c.isOpen { list.expandItem(c) }; reopen(c) } } }
        if let root { reopen(root) }
        showEmpty()
    }
    private func path(_ o: PDFOutline) -> String { var p = o.label ?? "", c = o.parent; while let x = c, x.parent != nil { p = (x.label ?? "") + "\u{1}" + p; c = x.parent }; return p }

    func mark(_ o: PDFOutline?) {
        guard let o else { return }
        var chain: [PDFOutline] = [], c = o.parent
        while let x = c, x.parent != nil { chain.insert(x, at: 0); c = x.parent }
        for x in chain { list.expandItem(x) }
        let r = list.row(forItem: o)
        guard r >= 0, r != list.selectedRow else { return }
        quiet = true; list.selectRowIndexes([r], byExtendingSelection: false); list.scrollRowToVisible(r); quiet = false
    }

    @objc func clicked() { guard !quiet, list.clickedRow >= 0, let o = list.item(atRow: list.clickedRow) as? PDFOutline else { return }; onPick?(o) }
    func outlineViewSelectionDidChange(_ n: Notification) { guard !quiet, let o = list.item(atRow: list.selectedRow) as? PDFOutline else { return }; onPick?(o) }

    func outlineView(_ v: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { ((item as? PDFOutline) ?? top)?.numberOfChildren ?? 0 }
    func outlineView(_ v: NSOutlineView, child i: Int, ofItem item: Any?) -> Any { ((item as? PDFOutline) ?? top)!.child(at: i)! }
    func outlineView(_ v: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? { GlassRowView() }
    func outlineView(_ v: NSOutlineView, isItemExpandable item: Any) -> Bool { ((item as? PDFOutline)?.numberOfChildren ?? 0) > 0 }
    func outlineView(_ v: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("title")
        let cell = v.makeView(withIdentifier: id, owner: nil) as? NSTableCellView ?? {
            let c = NSTableCellView(); c.identifier = id
            let t = NSTextField(wrappingLabelWithString: ""); t.maximumNumberOfLines = 2; t.lineBreakMode = .byWordWrapping; t.cell?.truncatesLastVisibleLine = true
            t.isSelectable = false; t.translatesAutoresizingMaskIntoConstraints = false
            c.addSubview(t); c.textField = t
            NSLayoutConstraint.activate([t.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 2), t.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -2),
                                         t.topAnchor.constraint(equalTo: c.topAnchor, constant: 6), t.bottomAnchor.constraint(equalTo: c.bottomAnchor, constant: -6)])
            return c
        }()
        cell.textField?.stringValue = (item as? PDFOutline)?.label ?? ""
        // the title's own cell width less its 2 each side: from the column's width it wraps 11 points early
        let r = v.row(forItem: item)
        cell.textField?.preferredMaxLayoutWidth = max(60, (r >= 0 ? v.frameOfCell(atColumn: 0, row: r).width : (column?.width ?? v.bounds.width)) - 4)
        return cell
    }
}

// ---------- the reader: one PDF, for a window to hold ----------

final class ReaderRoot: NSView {
    var onAppearance: (() -> Void)?
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); onAppearance?() }
}

/// The host places the reader's view, then calls start(), and stop() when it closes.
final class Reader: NSViewController {
    private(set) var url: URL
    private var watcher: DispatchSourceFileSystemObject?
    private var stopped = false
    private var reloading: DispatchWorkItem?
    var stamp: (Date, Int)?   // the file as last read or written: its modification time and size
    var loads = 0
    var placed = false   // \lv has put the page somewhere: the place remembered does not move it after
    private var waitingSync: (Int, String)?
    /// At most eight, the newest last. A build is told by its text: latexmk runs pdflatex more than once a build, each
    /// run writing the file anew (its dates and its ID changed).
    var builds: [(time: Date, data: Data, text: String)] = []
    private var lastRun: Date?
    private var lastWritten: Date?
    /// latexmk writes its record (<name>.fdb_latexmk) again only once a run's last pass is done. Nil: no record, not a
    /// latexmk build.
    private var runEnded: Bool? {
        let fdb = url.deletingPathExtension().appendingPathExtension("fdb_latexmk")
        guard let at = (try? FileManager.default.attributesOfItem(atPath: fdb.path))?[.modificationDate] as? Date else { return nil }
        guard let was = lastWritten else { return true }
        return at >= was
    }
    /// A pass whose references LaTeX has not resolved yet: a citation "(?)" or "[?]", a reference "??".
    static func unresolved(_ text: String) -> Bool { text.contains("??") || text.contains("(?") || text.contains("[?") }
    var pinned: (time: Date, data: Data, text: String)?
    private(set) var diff: DiffView?

    let pdf = ProofView()
    let contents = Contents()
    let bar = MarkBar()
    var asks = false { didSet { if !asks { clearArea(); askBar.show(false) } } }   // the host has a Chat to ask (ReaderAsk.swift): Proof's window, Papers' reader
    let askBar = AskBar()   // Ask by the bar (ReaderAsk.swift)
    var onAsk: @MainActor () -> Void = {}   // Ask pressed: the host opens the Chat on the words selected
    let areaBox = AreaBox()   // an area drawn with Option and a drag, for the Chat (ReaderAsk.swift)
    var area: (page: PDFPage, rect: CGRect)?   // in its page's points (set in ReaderAsk.swift)
    var onArea: @MainActor (Data, Int) -> Void = { _, _ in }   // its picture and page (from 1), drawn: the host's Chat told
    let signs = Signs()
    let cite = CitePopup()
    /// Papers' library, for what the paper read cites and who wrote it.
    var library: ReaderLibrary?
    let backPill = BackPill()
    let sketch = Sketch()
    var pickedMark: (PDFAnnotation, PDFPage)?
    let pickBar = PickBar()
    let noteHover = NoteHover()
    var hoverAt: NSPoint?   // where the pointer last was, in the window's points
    var hoverLater: DispatchWorkItem?
    var typing: TypedText?
    var onTool: ((Tool?) -> Void)?
    var onSelection: ((String, Int)?) -> Void = { _ in }   // its page counted from 1
    private(set) var scanned = false   // the PDF a scan, its words macOS's recognition (DocumentAnalysis)
    /// The words selected as a picture, the lines on their first page with a little room around them, at twice the
    /// page's size: what a scan's lines look like, for an agent to read where the recognition may be wrong.
    func selectionPicture() -> Data? {
        guard let sel = pdf.currentSelection, let page = sel.pages.first else { return nil }
        return Self.picture(of: sel.bounds(for: page), on: page)
    }
    static func picture(of rect: CGRect, on page: PDFPage, scale: CGFloat = 2, margin: Bool = true) -> Data? {
        let box = page.bounds(for: .cropBox), r = (margin ? rect.insetBy(dx: -6, dy: -4) : rect).intersection(box)
        guard r.width > 2, r.height > 2, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: Int(r.width * scale), height: Int(r.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(.white); ctx.fill(CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -(r.minX - box.minX), y: -(r.minY - box.minY))   // the box's corner where drawing starts
        page.draw(with: .cropBox, to: ctx)
        return ctx.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }
    var onFold: (() -> Void)?
    var notePopover: NSPopover?
    var noteShownAt: NSPoint?   // the scroll's place when the note opened, as the cite card's `shownAt`
    var pickLater: DispatchWorkItem?
    var inkGroup: (PDFAnnotation, PDFPage, TimeInterval)?
    var noteWatch: (NSPopover, Any)?
    var noteClosedBy: TimeInterval?
    var notesMade = Set<ObjectIdentifier>()
    var noteMoving: PDFAnnotation?
    var pickBarAnchor: CGPoint?   // the picked one's bar from its box's top left, kept while it is worked (Selected.swift)
    var selectionBarAtEnd = true
    var browsingList = false
    var marksDirty = false, saves = 0
    var saving: DispatchWorkItem?
    let pill = PagePill(alignment: .bottom)

    var onSearchKey: (() -> Void)?
    var onSearchEsc: (() -> Bool)?   // Esc on the page: the host's open search ended, if one is (ProofFind.swift)
    var onFound: (() -> Void)?
    var onPane: ((Pane) -> Void)?
    var sidebarOpen: () -> Bool = { false }

    var inverted = false
    var barInset: CGFloat = 0
    var onCard = false
    /// The scroll's left inset, as Preview's: with an inset PDFKit fits a fitted page to the room, centres one zoomed
    /// out in it, and lets one zoomed in run past its left.
    private lazy var slide = LiveSlide { [weak self] in self.map { [$0.pdf] } ?? [] }
    private(set) var leftInset: CGFloat = 0
    /// the scroller this far into the right inset, against what lies there (a host's card); nil, at the window's edge
    var scrollerBeside: CGFloat?
    private(set) var rightInset: CGFloat = 0
    private var lastWidth: CGFloat = 0
    private var kept: ProofView.ReadingPlace?, resizing: DispatchWorkItem?
    private var picked: (PDFOutline, CGFloat)?   // a section just chosen, and the line that left at the window's top
    private var sections: [(PDFOutline, CGFloat)]?
    var sectionsSeen: [(PDFOutline, CGFloat)]? { sections }
    private var firstTexts: [Int: CGFloat] = [:]

    init(url: URL) {
        self.url = url
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("a Reader is made in code") }

    /// As Preview's.
    func rotate(by degrees: Int) {
        guard let page = pdf.currentPage else { return }
        turn(page, to: ((page.rotation + degrees) % 360 + 360) % 360)
    }
    /// A paper's turn is written with the PDF; a build's is kept for the next builds, for the page with the same text.
    func turn(_ page: PDFPage, to rotation: Int) {
        page.rotation = rotation
        pdf.layoutDocumentView()
        if canMark { marksChanged() }
        else if let i = pdf.document?.index(for: page) { buildTurns[Sideways.key(page)] = rotation == ownRotation[i, default: 0] ? nil : rotation }
        turnMoved()
    }
    /// The page read, when it is set sideways (Sideways.swift): its turn button shown, lit while the page is upright.
    func turnMoved() {
        guard !diffWanted, let (n, _) = pdf.shownPage, let doc = pdf.document, let page = doc.page(at: n - 1) else { onTurn?(nil); return }
        guard let known = uprights[n - 1] else { askUpright(n - 1, in: doc); onTurn?(nil); return }
        guard let up = known, up != ownRotation[n - 1, default: 0] else { onTurn?(nil); return }
        onTurn?(SidebarModel.Turn(page: n, right: up == 90, upright: page.rotation == up))
    }
    /// found by the background copy, which reads the page's text for the marks too
    private func askUpright(_ i: Int, in doc: PDFDocument) {
        guard asking.insert(i).inserted else { return }
        cite.work.upright(onPage: i, in: doc) { [weak self] up in
            guard let self, self.pdf.document === doc else { return }
            self.asking.remove(i); self.uprights[i] = up; self.turnMoved()
        }
    }
    /// The turn button: the page read turned a quarter, the way that sets it upright, as Preview's button turns; its
    /// top then at the window's.
    func turnSideways() {
        guard let (n, _) = pdf.shownPage, let page = pdf.document?.page(at: n - 1), let up = uprights[n - 1] ?? nil,
              up != ownRotation[n - 1, default: 0] else { return }
        turn(page, to: (page.rotation + (up == 90 ? 90 : 270)) % 360)
        pdf.goToPage(n, markingJump: false)
        turnMoved()
    }

    override func loadView() {
        let root = ReaderRoot(frame: NSRect(x: 0, y: 0, width: 760, height: 980)); root.wantsLayer = true
        root.onAppearance = { [weak self] in self?.restyle() }
        pdf.translatesAutoresizingMaskIntoConstraints = false
        pdf.displayMode = .singlePageContinuous
        pdf.displayDirection = .vertical
        pdf.autoScales = true
        pdf.displaysPageBreaks = true
        pdf.pageBreakMargins = NSEdgeInsets(top: 0, left: 0, bottom: 6, right: 0)
        pdf.pageShadowsEnabled = true
        signs.reader = self
        pdf.pageOverlayViewProvider = signs   // before the document, or PDFKit never asks
        root.addSubview(pdf)
        AnnotationWatch.watch(pdf)

        pill.translatesAutoresizingMaskIntoConstraints = false
        sketch.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(sketch)
        root.addSubview(cite.tint)
        root.addSubview(pill)
        root.addSubview(bar)
        root.addSubview(areaBox)
        root.addSubview(askBar)
        askBar.model.onAsk = { [weak self] in
            guard let self else { return }
            self.bar.show(false); self.askBar.show(false)
            self.onAsk()
        }
        root.addSubview(noteHover)
        root.addSubview(pickBar)
        root.addSubview(cite)
        backPill.autoresizingMask = [.minXMargin, .maxXMargin, .maxYMargin]
        root.addSubview(backPill)
        backPill.model.go = { [weak self] in self?.pdf.jump(back: true) }
        pdf.onLinkJump = { [weak self] n in self?.linkJumped(from: n) }
        pdf.onBack = { [weak self] in self?.wentBack() }
        pdf.onPointer = { [weak self] p in self?.pointer(at: p) }
        pdf.onHover = { [weak self] q in self?.hoverNote(window: q) }
        noteHover.model.onOpen = { [weak self] in self?.openHoveredNote() }
        noteHover.onInside = { [weak self] in self?.hoverNote(window: self?.pdf.window?.mouseLocationOutsideOfEventStream) }
        pdf.onPointerLeft = { [weak self] in self?.pointerLeft() }
        pdf.onPress = { [weak self] p in self?.pressed(at: p) ?? false }
        cite.onClick = { [weak self] in self?.followCite() }
        cite.onRow = { [weak self] i in self?.followCited(i) }
        cite.onScroll = { [weak self] e in self?.cite.hide(); self?.pdf.scrollWheel(with: e) }
        bar.onTone = { [weak self] t in guard let self else { return }; self.markSelection(self.bar.kind.subtype, tone: t) }

        NSLayoutConstraint.activate([
            pdf.topAnchor.constraint(equalTo: root.topAnchor, constant: 0).named("pageTop"),
            pdf.leadingAnchor.constraint(equalTo: root.safeAreaLayoutGuide.leadingAnchor),
            pdf.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            pdf.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            sketch.topAnchor.constraint(equalTo: pdf.topAnchor), sketch.bottomAnchor.constraint(equalTo: pdf.bottomAnchor),
            sketch.leadingAnchor.constraint(equalTo: pdf.leadingAnchor), sketch.trailingAnchor.constraint(equalTo: pdf.trailingAnchor),
            pill.leadingAnchor.constraint(equalTo: root.leadingAnchor), pill.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            pill.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -(14 - PagePill.margin)),
            pill.heightAnchor.constraint(equalToConstant: PagePill.height + 2 * PagePill.margin)
        ])
        view = root

        contents.onPick = { [weak self] o in self?.browseList { self?.go(to: o, markingJump: false) } }
        contents.list.onEnter = { [weak self] o in self?.browseList { self?.go(to: o, markingJump: false) }; self?.backToPage() }
        contents.list.onLeave = { [weak self] in self?.backToPage() }
        contents.list.onToggle = { [weak self] in self?.onPane?(.contents) }
        contents.pages.onPick = { [weak self] n in self?.browseList { self?.pdf.goToPage(n, markingJump: false) } }
        contents.apartShown = { [weak self] in self?.markContents() }
        contents.pages.onEnter = { [weak self] n in self?.browseList { self?.pdf.goToPage(n, markingJump: false) }; self?.backToPage() }
        contents.pages.onLeave = { [weak self] in self?.backToPage() }
        contents.pages.onToggle = { [weak self] in self?.onPane?(.pages) }
        pdf.onBackward = { [weak self] page, at in
            guard let self else { return }
            guard self.hasSyncTeX else { NSSound.beep(); self.say(Self.noSyncTeX); return }
            guard let hit = backwardSearch(pdf: self.url.path, page: page, x: at.x, y: at.y) else { NSSound.beep(); return }
            guard FileManager.default.fileExists(atPath: hit.file) else { NSSound.beep(); self.say(String(localized: "Not found: \((hit.file as NSString).lastPathComponent)", comment: "The source file SyncTeX names is not on disk")); return }
            showInEditor(file: hit.file, line: hit.line) { [weak self] why in if let why { NSSound.beep(); self?.say(why) } }
        }
        pdf.onSearchKey = { [weak self] in self?.onSearchKey?() }
        pdf.onInvert = { [weak self] in self?.toggleInvert() }
        pdf.onRotate = { [weak self] d in self?.rotate(by: d) }
        pdf.onContents = { [weak self] in self?.onPane?(.contents) }
        pdf.onPages = { [weak self] in self?.onPane?(.pages) }
        pdf.onRelease = { [weak self] e, p in self?.updateBar(); if e.clickCount == 1 { self?.clicked(at: p) } }
        pdf.onToolDown = { [weak self] e in self?.toolDown(e) }
        pdf.onPickDown = { [weak self] e in self?.pickDown(e) ?? false }
        pdf.onPickKey = { [weak self] e in self?.pickKey(e) ?? false }
        pdf.onMarkCursor = { [weak self] p in self?.markCursor(at: p) }
        pdf.onEsc = { [weak self] toolOn in
            if !toolOn, self?.area != nil { self?.clearArea(); return }
            if toolOn { self?.setTool(nil) } else { self?.onFold?() }
        }
        pdf.onAreaDown = { [weak self] e in self?.drawArea(e) ?? false }
        pdf.onPlainDown = { [weak self] in self?.clearArea() }
        NotificationCenter.default.addObserver(forName: .PDFViewSelectionChanged, object: pdf, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.updateBar()
            let sel = self.pdf.currentSelection
            let words = (sel?.string ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if let sel, let page = sel.pages.first, let doc = self.pdf.document, !words.isEmpty { self.onSelection((words, doc.index(for: page) + 1)) } else { self.onSelection(nil) }
        }
        NotificationCenter.default.addObserver(forName: .PDFViewScaleChanged, object: pdf, queue: .main) { [weak self] _ in self?.scaleChanged() }
        pdf.onZoom = { [weak self] s in self?.showZoom(s) }
        contents.marks.onChoose = { [weak self] a, p in self?.browse(to: a, on: p) }
        contents.marks.onEnter = { [weak self] a, p in self?.enter(a, on: p) }
        contents.marks.onDelete = { [weak self] in self?.deleteChosen() }
        contents.marks.onLeave = { [weak self] in self?.backToPage() }
        contents.results.onPick = { [weak self] i in self?.goToMatch(i); self?.backToPage() }
        contents.results.onLeave = { [weak self] in self?.backToPage() }
        pdf.onStep = { [weak self] in guard let self else { return }; self.contents.results.choose(self.pdf.matchAt); self.onFound?() }
        pdf.onSearchEsc = { [weak self] in self?.onSearchEsc?() ?? false }
        NotificationCenter.default.addObserver(forName: .PDFDocumentDidFindMatch, object: nil, queue: .main) { [weak self] n in
            guard let self, self.seeking != nil, (n.object as? PDFDocument) === self.pdf.document,
                  let m = n.userInfo?["PDFDocumentFoundSelection"] as? PDFSelection else { return }
            if HiddenText.hides(m) { return }   // a copy the page clips away (HiddenText.swift): never shown, never found
            self.found.append(m); self.flushSoon()
        }
        NotificationCenter.default.addObserver(forName: .PDFDocumentDidEndFind, object: nil, queue: .main) { [weak self] n in
            // a search cancelled for the next ends too: the next one, already running, is not ended by it
            guard let self, self.seeking != nil, let doc = n.object as? PDFDocument, doc === self.pdf.document, !doc.isFinding else { return }
            self.flush(); self.seeking = nil; self.foundAll()
        }
        NotificationCenter.default.addObserver(forName: .PDFViewVisiblePagesChanged, object: pdf, queue: .main) { [weak self] _ in self?.pdf.refreshMarks() }
    }

    /// Once the host has placed the view.
    func start() {
        stopped = false
        restyle()
        cornersChanged()
        if builds.isEmpty { builds = BuildStore.load(for: url) }
        load(keepPlace: false)
        /* the column's Diff button told at once, and the comparison made ahead: the file read may be the last build
           kept, and then nothing new tells it */
        buildsChanged()
        noInset()
        watch()
        follow()
    }
    func stop() { closeNote(); saveNow(); remember(); stopped = true; watcher?.cancel(); watcher = nil }

    /// While Capsule Papers holds the reader: a mark's undo is only ever the shown file's, since its steps name that
    /// document's marks.
    var ownsUndo = false
    private var ownUndo = UndoManager()
    var keepsRecent = false
    private var recent: [(path: String, doc: PDFDocument, stamp: (Date, Int)?, undo: UndoManager)] = []
    static let recentKept = 3
    override var undoManager: UndoManager? { ownsUndo ? ownUndo : super.undoManager }
    /// The Edit menu's Undo and Redo, which the window would answer with its own undo manager: answered here first.
    @objc func undo(_ sender: Any?) { ownUndo.undo() }
    @objc func redo(_ sender: Any?) { ownUndo.redo() }
    override func responds(to s: Selector!) -> Bool {
        if !ownsUndo, s == #selector(undo(_:)) || s == #selector(redo(_:)) { return false }
        return super.responds(to: s)
    }
    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(undo(_:)) { item.title = ownUndo.undoMenuItemTitle; return ownUndo.canUndo }
        if item.action == #selector(redo(_:)) { item.title = ownUndo.redoMenuItemTitle; return ownUndo.canRedo }
        return true
    }
    /// follow()'s watches are the view's own and stay: made again, each switch would add another set.
    func switchFile(to new: URL) {
        guard new.standardizedFileURL != url.standardizedFileURL else { return }
        if typing != nil { endTyping() }
        closeNote(); unpick(); saveNow(); remember()
        watcher?.cancel(); watcher = nil; reloading?.cancel(); reloading = nil
        if diffShown { hideDiff() }
        endFind()
        builds = []; pinned = nil; prepared = nil; preparing = nil; diffWanted = false; lastRun = nil; lastWritten = nil; waitingSync = nil
        stamp = nil; placed = false; kept = nil; picked = nil; resizing?.cancel(); resizing = nil
        inkGroup = nil; notesMade = []; noteMoving = nil; hoverLater?.cancel(); hoverLater = nil; noteHover.show(nil)
        pdf.clearSelection(); pdf.back = []; pdf.forward = []; backPill.hide()
        signs.forget(); cite.hide(); cite.forget()
        if keepsRecent, let d = pdf.document {
            recent.removeAll { $0.path == url.path }
            recent.append((url.path, d, stampNow, ownUndo))
            if recent.count > Self.recentKept { recent.removeFirst() }
        }
        let came = recent.firstIndex { $0.path == new.path }.map { recent.remove(at: $0) }
        url = new
        stopped = false
        let fresh = came.flatMap { c in stampNow.map { n in c.stamp.map { n == $0 } ?? false } } ?? false
        ownUndo = fresh ? came!.undo : UndoManager()
        builds = BuildStore.load(for: url)
        load(keepPlace: false, kept: fresh ? came!.doc : nil)
        /* a turn later: PDFKit keeps the last document's zoom until laid out again, and takes its current page from its
           own going and laying out, not from a place put back in the turn its document changed */
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let at = self.pdf.readingPlace, was = self.pdf.scaleFactor
            if self.pdf.autoScales { self.pdf.layoutDocumentView() }
            if abs(self.pdf.scaleFactor - was) > 0.001, let at { self.pdf.setReadingPlace(at); self.kept = self.pdf.readingPlace }
            let middle = NSPoint(x: self.pdf.bounds.midX, y: (self.pdf.bounds.minY + self.pdf.bounds.maxY - self.barInset) / 2)
            if let place = self.pdf.readingPlace, let page = self.pdf.page(for: middle, nearest: true), page != self.pdf.currentPage {
                self.pdf.go(to: page); self.pdf.setReadingPlace(place); self.kept = self.pdf.readingPlace
            }
        }
        buildsChanged()
        noInset()
        watch()
    }

   // ---------- the page number, while the page moves ----------

    func follow() {
        if let s = pdf.scroller { CentringClip.adopt(s) }
        guard let clip = pdf.scroller?.contentView else { DispatchQueue.main.async { [weak self] in self?.follow() }; return }
        clip.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in self?.moved() }
        // PDFKit fits the page again on a width change and keeps its middle; the top line is kept instead
        pdf.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: pdf, queue: .main) { [weak self] _ in self?.widthChanged() }
        // a mouse connected or the setting changed: AppKit sets every scroll view to the new style, and the strip changes
        NotificationCenter.default.addObserver(forName: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { guard let self else { return }; let keep = self.pdf.readingPlace; self.noInset(); self.pdf.layoutDocumentView(); if let k = keep { self.pdf.setReadingPlace(k) } }
        }
        if let s = pdf.scroller {
            zoomWatch = ZoomWatch(s, ended: { [weak self] in DispatchQueue.main.async { self?.fitted(ended: true) } })   // PDFKit takes a pinch a turn later
        }
    }
    private var zoomWatch: ZoomWatch?
    private var pinching: Bool { zoomWatch?.pinching == true }
    private func zoomMoved() {
        guard let z = zoomWatch?.change(scale: pdf.scaleFactor) else { return }
        fitted(ended: false)
        guard !pdf.autoScales || pinching, pdf.zoomTarget == nil, Date() >= placingUntil, Date() >= quietUntil, resizing == nil, !pdf.resizingFrame else { return }
        showZoom(z)
    }
    /// The scroll view's magnification changes by itself in a smart zoom or a pinch on its way, which PDFKit is not
    /// told of, and so stays fitted to the width. Judged by the scroll view's zoom, which PDFKit's scale follows only
    /// once a pinch is over.
    private func fitted(ended: Bool) {
        let fit = pdf.scaleFactorForSizeToFit, z = pdf.scroller?.magnification ?? pdf.scaleFactor
        guard fit > 0 else { return }
        let off = abs(z - fit) / fit > 0.01
        if off, pdf.autoScales { pdf.autoScales = false } else if ended, !off, !pdf.autoScales { pdf.autoScales = true }
    }
    func setInsets(left l: CGFloat, right r: CGFloat) {
        guard abs(l - leftInset) > 0.25 || abs(r - rightInset) > 0.25 else { return }
        let keep = pdf.readingPlace
        slide.step(in: pdf.window)
        leftInset = l; rightInset = r
        noInset()
        diff?.needsLayout = true
        pdf.layoutDocumentView()
        if let k = keep { pdf.setReadingPlace(ProofView.ReadingPlace(x: pdf.readingPlace?.x ?? k.x, line: k.line)) }
        kept = pdf.readingPlace
        titleMoved()
    }
    func widthChanged() {
        guard abs(pdf.frame.width - lastWidth) > 0.5 else { return }
        lastWidth = pdf.frame.width
        slide.step(in: pdf.window)
        guard let keep = kept else { return }
        sections = nil; firstTexts = [:]
        resizing?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            // the place as it is when this runs, not as it was when the width began to change: a restore may have come between
            self.pdf.layoutDocumentView(); self.pdf.setReadingPlace(self.kept ?? keep); self.resizing = nil; self.kept = self.pdf.readingPlace
        }
        resizing = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: work)
        pdf.setReadingPlace(keep)
    }
    func say(_ text: String, for seconds: Double = 3, kind: PagePill.Kind = .note) {
        pill.show(text, kind, for: seconds)
    }
    static var noSyncTeX: String { String(localized: "No SyncTeX data: build with -synctex=1", comment: "Keep -synctex=1 as it is: the LaTeX option") }
    /// TeX's SyncTeX file beside the PDF (written when built with -synctex=1).
    var hasSyncTeX: Bool {
        let base = url.deletingPathExtension().path
        return [".synctex.gz", ".synctex", ".synctex(busy)"].contains { FileManager.default.fileExists(atPath: base + $0) }
    }
    private var wasFitted = true, quietUntil = Date.distantPast
    private var placingUntil = Date.distantPast
    private func donePlacing() { placingUntil = Date().addingTimeInterval(0.15) }
    private func scaleChanged() {
        cite.hide()
        closeNote()
        let fitted = pdf.autoScales
        defer { wasFitted = fitted }
        guard Date() >= quietUntil, !fitted || !wasFitted else { return }
        showZoom(pdf.scaleFactor)
    }
    private func showZoom(_ scale: CGFloat) {
        pill.show("\(Int((scale * 100).rounded()))%", .zoom, for: 1.2) { [weak self] in self?.remember() }
    }
   // ---------- the title riding up with the page ----------

    /// In the window's points, 0 at the top.
    var onPageUp: ((CGFloat) -> Void)?
    private var told: CGFloat = -1
    private func titleMoved() {
        guard let sv = pdf.scroller, let doc = sv.documentView else { return }
        let top = doc.convert(NSPoint(x: 0, y: sv.depth(0)), to: sv)
        let rest = sv.isFlipped ? barInset : sv.bounds.height - barInset
        let up = min(max(0, sv.isFlipped ? rest - top.y : top.y - rest), barInset + 8)
        guard abs(up - told) > 0.1 else { return }
        told = up
        onPageUp?(up)
    }

    func moved() {
        titleMoved()
        cite.pageMoved(to: pdf.scroller?.contentView.bounds.origin)
        noteMoved(to: pdf.scroller?.contentView.bounds.origin)
        backMoved()
        PageCorners.apply(to: pdf)   // pages come into view in views of their own: rounded as they come
        zoomMoved()
        guard pdf.document != nil, let (n, of) = pdf.shownPage else { return }
        turnMoved()
        if pdf.jumping || (resizing == nil && !pdf.resizingFrame) { kept = pdf.readingPlace }
        if sidebarOpen() { if contents.mode == .contents { contents.mark(section()) } else if contents.mode == .pages { contents.pages.mark(n) } }
        else {
            if contents.shown(.contents) { contents.mark(section()) }
            if contents.shown(.pages) { contents.pages.mark(n) }
        }
        positionBar()
        positionPickBar()
        positionArea()
        if hoverAt != nil { hoverNote(window: hoverAt) }
        if Date() >= placingUntil, !pinching, resizing == nil, !pdf.resizingFrame { pill.show("\(n) / \(of)", .place, for: 1.0) { [weak self] in self?.remember() } }
    }

   // ---------- the sidebar's lists ----------

    func backToPage() { browsingList = false; view.window?.makeFirstResponder(pdf) }
    func browseList(_ go: @escaping () -> Void) {
        if !browsingList { pdf.markJump(); browsingList = true }
        pdf.willJump(); go()
    }
    func focusContents() {
        if contents.mode == .chat { return }
        if contents.mode == .contents { contents.mark(section()); view.window?.makeFirstResponder(contents.list) }
        else if contents.mode == .marks { view.window?.makeFirstResponder(contents.marks) }
        else { contents.fitPages(); if let (n, _) = pdf.shownPage { contents.pages.mark(n) }; view.window?.makeFirstResponder(contents.pages) }
    }
    func markContents() { if let (n, _) = pdf.shownPage { contents.mark(section()); contents.pages.mark(n) } }
    func contentsHidden() {
        if view.window?.firstResponder === contents.list || view.window?.firstResponder === contents.pages { view.window?.makeFirstResponder(pdf) }
    }

    func place(of o: PDFOutline) -> CGFloat? {
        guard let d = o.destination ?? (o.action as? PDFActionGoTo)?.destination, let page = d.page,
              let s = pdf.scroller, let doc = s.documentView else { return nil }
        let b = page.bounds(for: .mediaBox)
        let y = d.point.y >= CGFloat(kPDFDestinationUnspecifiedValue) / 2 || d.point.y > b.maxY ? b.maxY : d.point.y
        return s.depths(of: doc.convert(pdf.convert(CGRect(x: 0, y: y, width: 1, height: 1), from: page), from: view)).top
    }
    func firstText(at depth: CGFloat) -> CGFloat? {
        guard let s = pdf.scroller, let doc = s.documentView, let d = pdf.document else { return nil }
        let at = pdf.convert(NSPoint(x: s.contentView.bounds.midX, y: s.depth(depth + 8)), from: doc)   // past the gap between pages
        guard let page = pdf.page(for: at, nearest: true) else { return nil }
        let i = d.index(for: page)
        if let t = firstTexts[i] { return t }
        guard let text = page.string, let k = text.firstIndex(where: { !$0.isWhitespace }) else { return nil }
        let b = page.characterBounds(at: text.distance(from: text.startIndex, to: k))
        let top = s.depths(of: doc.convert(pdf.convert(b, from: page), from: view)).top
        firstTexts[i] = top
        return top
    }

    /// One length for the heading's room and for how far the page may move with its section still chosen, as the
    /// scrollspies' fix has it.
    static let headingRoom: CGFloat = 12
    func go(to o: PDFOutline, markingJump: Bool = true) {
        guard let y = place(of: o), let x = pdf.readingPlace?.x else { NSSound.beep(); return }
        if markingJump { pdf.markJump() }
        pdf.setReadingPlace(ProofView.ReadingPlace(x: x, line: y - Self.headingRoom))
        if let here = pdf.readingPlace?.line { picked = (o, here) }
        if sidebarOpen() { contents.mark(o) }
    }
    func section() -> PDFOutline? {
        guard let root = pdf.document?.outlineRoot, let s = pdf.scroller, s.documentView != nil else { return nil }
        // not to the point: a sidebar sliding out refits the page, which moves it a few points on the way
        if let (o, at) = picked, let here = pdf.readingPlace?.line, abs(here - at) < Self.headingRoom { return o }
        picked = nil
        // read each time, not kept: an outline is short, and positions read before PDFKit had laid the pages out were wrong
        var all: [(PDFOutline, CGFloat)] = []
        func walk(_ o: PDFOutline) { for i in 0..<o.numberOfChildren { if let c = o.child(at: i) { if let y = place(of: c) { all.append((c, y)) }; walk(c) } } }
        walk(root)
        sections = all
        let (top, bottom) = s.depths(of: s.contentView.bounds)
        let atEnd = top >= pdf.depthRange(s).end - 1
        let line = atEnd ? bottom - 24 : max(top, firstText(at: top) ?? top) + 60   // 60 points of the page, at any zoom
        return sections?.last(where: { $0.1 <= line })?.0 ?? sections?.first?.0
    }

   // ---------- the place, remembered for the next time the file is opened ----------

    static let placesKey = "places"
    /// The place's middle point across is kept as "mid"; "x", the scroll's left edge, as older places were kept and are
    /// still read.
    func remember() {
        guard let o = pdf.origin, let p = pdf.readingPlace else { return }
        var all = UserDefaults.standard.dictionary(forKey: Reader.placesKey) ?? [:]
        all[url.path] = ["x": Double(o.x), "mid": Double(p.x), "depth": Double(p.line), "scale": Double(pdf.scaleFactor),
                         "auto": pdf.autoScales]   // y: the line at the window's top
        if all.count > 300 { all.removeValue(forKey: all.keys.first!) }
        UserDefaults.standard.set(all, forKey: Reader.placesKey)
    }
    func moved(to new: URL) {
        let old = url
        guard new.standardizedFileURL != old.standardizedFileURL else { return }
        url = new
        var all = UserDefaults.standard.dictionary(forKey: Reader.placesKey) ?? [:]
        if let p = all.removeValue(forKey: old.path) { all[new.path] = p; UserDefaults.standard.set(all, forKey: Reader.placesKey) }
        reloading?.cancel(); reloading = nil
        watch()
    }
    func restorePlace() -> Bool {
        guard let p = UserDefaults.standard.dictionary(forKey: Reader.placesKey)?[url.path] as? [String: Any],
              let left = p["x"] as? Double, let s = pdf.scroller else { return false }
        let depth = p["depth"] as? Double, y = p["y"] as? Double
        guard depth != nil || y != nil else { return false }
        if (p["auto"] as? Bool) == false, let k = p["scale"] as? Double { pdf.autoScales = false; pdf.scaleFactor = CGFloat(k) }
        pdf.layoutDocumentView()
        let x = (p["mid"] as? Double).map { CGFloat($0) } ?? CGFloat(left) + pdf.middleAcross(s)
        // "y", as places were kept before depths: the document view's own y of the window's top, which macOS 26 counts from the foot
        pdf.setReadingPlace(ProofView.ReadingPlace(x: x, line: depth.map { CGFloat($0) } ?? s.depth(CGFloat(y!))))
        kept = pdf.readingPlace
        return true
    }

    func keep(_ p: ProofView.ReadingPlace) { pdf.setReadingPlace(p); kept = pdf.readingPlace }

    /// PDFKit's shadow is drawn square, so it is off under rounded pages.
    func cornersChanged() {
        diff?.corners()
        let round = PageCorners.radius > 0
        if pdf.pageShadowsEnabled == round { pdf.pageShadowsEnabled = !round }
        PageCorners.apply(to: pdf)
        if let d = pdf.document { contents.pages.document = d }
    }

    func restyle() {
        if onCard {
            pdf.backgroundColor = .clear
            if pdf.pageBreakMargins.bottom != 8 { pdf.pageBreakMargins = NSEdgeInsets(top: 0, left: 0, bottom: 8, right: 0) }
            if let sv = pdf.scroller { sv.drawsBackground = false; sv.backgroundColor = .clear; sv.contentView.drawsBackground = false; sv.contentView.backgroundColor = .clear }
            if pdf.scroller == nil { DispatchQueue.main.async { [weak self] in self?.restyle() } }   // PDFKit makes its scroll view a turn later
            return
        }
        let ground = Look.ground(in: view.effectiveAppearance)
        // inverted pages invert the ground with them: given its inverse, it shows as itself
        pdf.backgroundColor = inverted ? NSColor(red: 1 - ground.redComponent, green: 1 - ground.greenComponent, blue: 1 - ground.blueComponent, alpha: 1) : ground
    }

    /// In a window AppKit keeps the scroll bar below the top inset whatever its own inset says (a negative top
    /// scrollerInset moves it only in a scroll view outside a window). The system's own inset changes, and PDFKit lays
    /// the pages out again each time.
    func noInset() {
        guard let s = pdf.scroller else { DispatchQueue.main.async { [weak self] in self?.noInset() }; return }
        CentringClip.adopt(s)
        s.automaticallyAdjustsContentInsets = false
        /* with a mouse AppKit gives the scroller a strip of its own beside the clip, but PDFKit fits a page to the
           scroll view's whole width less its insets: the strip goes in the right inset, so the page is fitted beside it */
        let strip = s.scrollerStyle == .legacy ? (s.verticalScroller?.frame.width ?? 0) : 0, right = rightInset + strip
        if abs(s.contentInsets.top - barInset) > 0.5 || abs(s.contentInsets.left - leftInset) > 0.25 || s.contentInsets.bottom != 0 || abs(s.contentInsets.right - right) > 0.25 {
            s.contentInsets = NSEdgeInsets(top: barInset, left: leftInset, bottom: 0, right: right)
            /* the right inset is the page's margin and the scroller's strip, not something over the pages, as the
               scroll view takes an inset to be: the scroller stays at the window's edge */
            s.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: -(scrollerBeside ?? right))
        }
    }

    func toggleInvert() {
        cite.hide()
        inverted.toggle()
        pdf.wantsLayer = true
        if inverted, let inv = CIFilter(name: "CIColorInvert"), let hue = CIFilter(name: "CIHueAdjust") {
            hue.setValue(Double.pi, forKey: kCIInputAngleKey)   // inverted, then turned back round: a figure's colours keep their hue
            pdf.contentFilters = [inv, hue]
        } else { pdf.contentFilters = [] }
        signs.refresh()
        for side in [diff?.before, diff?.now] { side?.contentFilters = pdf.contentFilters }
        restyle()
    }

   // ---------- the diff: what a rebuild changed (Diff.swift) ----------

    var diffShown: Bool { diff?.showing ?? false }
    private(set) var diffWanted = false
    var canDiff: Bool { pinned != nil || builds.count >= 2 }
    var onDiffState: (() -> Void)?
    var onTurn: ((SidebarModel.Turn?) -> Void)?
    /// each page's rotation as the file has it, by its index; each page's upright rotation once read (Sideways.upright)
    private var ownRotation: [Int: Int] = [:]
    private var uprights: [Int: Int?] = [:], asking: Set<Int> = []
    /// a build's pages turned in Proof, by their text (Sideways.key), turned again in each build read
    private var buildTurns: [String: Int] = [:]
    var onWash: ((Bool) -> Void)?
    private var baseline: (time: Date, data: Data, text: String)? { pinned ?? (builds.count >= 2 ? builds[builds.count - 2] : nil) }
    static func when(_ t: Date) -> String {
        let cal = Calendar.current, f = DateFormatter()
        if cal.isDateInToday(t) { f.dateFormat = "HH:mm"; return f.string(from: t) }
        if cal.isDateInYesterday(t) { f.dateFormat = "HH:mm"; return String(localized: "\(f.string(from: t)) yesterday", comment: "A build's time made yesterday") }
        f.setLocalizedDateFormatFromTemplate("dMMM HH:mm"); return f.string(from: t)
    }
    func toggleDiff() { if diffShown { hideDiff() } else { showDiff() } }
    func showDiff() {
        guard let cur = builds.last, let base = baseline else { NSSound.beep(); say(String(localized: "No earlier build to compare")); return }
        let d = diff ?? makeDiff()
        guard !d.opening else { return }
        diffWanted = true; onDiffState?(); turnMoved()
        cite.hide(); bar.show(false, animated: false)
        askBar.show(false, animated: false)
        d.show(before: base.data, now: cur.data, pinned: pinned.map { Self.when($0.time) }, keepPlace: false, opening: true, ready: readyDiff)
        d.keys()
    }
    func hideDiff() {
        guard let d = diff, d.showing else { return }
        diffWanted = false; onDiffState?(); turnMoved()
        d.dismiss()
        backToPage()
    }
    func pinBuild(_ on: Bool) { pinned = on ? builds.last : nil; if diffShown { refreshDiff() }; buildsChanged() }
    func pinBuild(at time: Date) { if let b = builds.first(where: { $0.time == time }) { pinned = b; if diffShown { refreshDiff() }; buildsChanged() } }
    func buildsChanged() { onDiffState?(); prepareDiff() }
    /// Known by the two builds' times: latexmk's second run of a build keeps its time and its text.
    private var prepared: (key: String, result: BuildDiff.Result)?
    private var preparing: String?
    private var diffKey: String? {
        guard let cur = builds.last, let base = baseline else { return nil }
        return "\(base.time.timeIntervalSince1970)|\(cur.time.timeIntervalSince1970)"
    }
    private var readyDiff: BuildDiff.Result? { prepared.flatMap { $0.key == diffKey ? $0.result : nil } }
    func prepareDiff() {
        guard let key = diffKey, prepared?.key != key, preparing != key, let cur = builds.last, let base = baseline else { return }
        preparing = key
        let old = base.data, new = cur.data
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let a = PDFDocument(data: old), let b = PDFDocument(data: new) else { return }
            let r = BuildDiff.compare(before: a, now: b)
            DispatchQueue.main.async {
                guard let self else { return }; if self.preparing == key { self.preparing = nil }; self.prepared = (key, r)
            }
        }
    }
    func refreshDiff() {
        guard let d = diff, let cur = builds.last, let base = baseline else { return }
        d.show(before: base.data, now: cur.data, pinned: pinned.map { Self.when($0.time) }, keepPlace: true, ready: readyDiff)
    }
    private func makeDiff() -> DiffView {
        let d = DiffView(); d.reader = self
        d.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(d)   // over everything of the reader's: the page number's badge, invisible between showings, would take the bar's clicks
        NSLayoutConstraint.activate([d.topAnchor.constraint(equalTo: view.topAnchor), d.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                                     d.leadingAnchor.constraint(equalTo: view.leadingAnchor), d.trailingAnchor.constraint(equalTo: view.trailingAnchor)])
        diff = d
        return d
    }

   // ---------- the file, and the file again ----------

    /// The file as it is on disk now: its modification time and size.
    var stampNow: (Date, Int)? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return attrs.flatMap { a in (a[.modificationDate] as? Date).map { ($0, (a[.size] as? Int) ?? 0) } }
    }
    var stale: Bool { guard let n = stampNow, let was = stamp else { return stamp == nil }; return n != was }

    /// `kept`: the file's document still open from before (switchFile, a recent file), shown again without reading the file.
    func load(keepPlace: Bool, kept: PDFDocument? = nil) {
        let now = stampNow
        if keepPlace, let n = now, let was = stamp, n == was { return }
        guard let doc = kept ?? SpaceWidths.document(at: url) else { return }   // written halfway (PDFKit refuses it): the next change reads it again
        if kept == nil {
            doc.delegate = ProofAnnotations.shared   // its sticky notes and texts drawn as Proof draws them, before a page is read
            PageText.readStyles(doc, from: url)   // each text's font and colour, which PDFKit drops on reading
            loads += 1
        }
        stamp = now
        /* a LaTeX build's kept for the diff, which follows it; no other PDF's, which has no diff: its whole file read
           and its text taken from every page at each opening for nothing (0.18 s of a 23 MB paper's). Its text is read
           off the main thread by the citation work's copy, made from these bytes, which reads the same text for the
           marks */
        var building: Data?
        if hasSyncTeX, let data = try? Data(contentsOf: url), builds.last?.data != data { building = data }
        cite.hide(); cite.forget(reading: building)
        if let data = building {
            // as they stand now: latexmk may write its record once this run ends, before the text is read
            let at = Date(), soon = at.timeIntervalSince(lastRun ?? .distantPast) < 30, ended = runEnded, from = url
            lastRun = at; lastWritten = now?.0
            cite.work.text(of: doc) { [weak self] text in
                guard let self, self.url == from else { return }
                self.built(data, text: text, at: at, soon: soon, ended: ended, keepPlace: keepPlace)
            }
        }
        quietUntil = Date().addingTimeInterval(1)
        if let (line, tex) = waitingSync { waitingSync = nil; DispatchQueue.main.async { [weak self] in self?.show(line: line, tex: tex) } }
        sections = nil; firstTexts = [:]
        func swapIn() {
            placingUntil = .distantFuture
            let origin = keepPlace ? pdf.scroller?.contentView.bounds.origin : nil
            let scale = pdf.scaleFactor, auto = pdf.autoScales
            ownRotation = [:]; uprights = [:]; asking = []
            for i in 0..<doc.pageCount {
                guard let p = doc.page(at: i) else { continue }
                ownRotation[i] = p.rotation
                if !buildTurns.isEmpty, let r = buildTurns[Sideways.key(p)] { p.rotation = r }
            }
            scanned = DocumentAnalysis.set(pdf, for: doc)   // before the document: PDFKit starts its analysis as pages are shown
            // PDFKit fits a document given to a view with no size at its least scale, 0.1, and refits it later; with a
            // mouse's scroll bars the scroll it makes in between reads as a zoom away from fitted (fitted(ended:)),
            // which stops the fit
            if pdf.frame.isEmpty { view.layoutSubtreeIfNeeded() }
            pdf.document = doc
            library?.opened(doc, url: url)
            contents.show(doc.outlineRoot)
            contents.pages.document = doc
            contents.marks.reload(doc); contents.showEmpty()
            if !auto { pdf.scaleFactor = scale }
            noInset()
            turnMoved()
            guard let o = origin else {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    defer { self.donePlacing() }
                    guard !self.placed else { return }
                    if !self.restorePlace() { self.pdf.scrollToEnd(false); self.kept = self.pdf.readingPlace }
                }
                return
            }
            let put = { [weak self] in
                self?.pdf.layoutDocumentView(); self?.pdf.setOrigin(o)
            }
            put(); DispatchQueue.main.async { [weak self] in put(); self?.donePlacing() }   // and once PDFKit has laid the new pages out
        }
        swapIn()
    }

    /// A build's text read (load): a build of its own, or in place of the last when it is LaTeX's next run of it.
    private func built(_ data: Data, text: String, at: Date, soon: Bool, ended: Bool?, keepPlace: Bool) {
        let again = builds.last?.text == text
        /* a pass of the same run: told by latexmk's record when there is one (a citation just added prints as a bare
           "?", which no reading of the text can tell from a question), else by a reference not yet resolved, as
           latexmk's first run writes */
        let pass = !again && soon && !builds.isEmpty && (ended.map { !$0 } ?? (builds.last.map { Self.unresolved($0.text) } == true))
        let b = again ? (builds[builds.count - 1].time, data, text) : (at, data, text)
        if again || pass { builds[builds.count - 1] = b } else { builds.append(b); if builds.count > BuildStore.kept { builds.removeFirst() } }
        BuildStore.save(b, for: url, replacing: again || pass)
        if !again, diffShown { refreshDiff() }
        buildsChanged()
    }

    func watch() {
        watcher?.cancel(); watcher = nil
        guard !stopped else { return }
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { awaitFile(); return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename], queue: .main)
        src.setEventHandler { [weak self] in
            guard let self else { return }
            let gone = src.data.contains(.delete) || src.data.contains(.rename)
            self.reloading?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.load(keepPlace: true); if gone { self?.watch() } }
            self.reloading = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)   // a build writes in bursts: read once it has stopped
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        watcher = src
    }
    private func awaitFile() {
        let dir = open(url.deletingLastPathComponent().path, O_EVTONLY)
        guard dir >= 0 else { DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.watch() }; return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: dir, eventMask: [.write, .delete, .rename], queue: .main)
        src.setEventHandler { [weak self] in self?.watch() }
        src.setCancelHandler { close(dir) }
        src.resume()
        watcher = src
    }

   // ---------- SyncTeX, forward ----------

    func show(line: Int, tex: String, tries: Int = 0) {
        // a build may have just ended: read now, before the line is found; a build still running (TeX's.synctex(busy)
        // there) or a PDF not yet whole (PDFKit refuses it): tried again a little later
        let busy = FileManager.default.fileExists(atPath: url.deletingPathExtension().path + ".synctex(busy)")
        if !busy { reloading?.cancel(); load(keepPlace: pdf.document != nil) }
        if busy || stale {
            waitingSync = (line, tex)
            if tries < 40 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self, let w = self.waitingSync, w == (line, tex) else { return }
                self.show(line: line, tex: tex, tries: tries + 1) } }
            return
        }
        waitingSync = nil
        guard hasSyncTeX else { say(Self.noSyncTeX); return }
        guard let doc = pdf.document,
              let (n, found) = pickBoxes(forwardSearch(pdf: url.path, tex: tex, line: line),
                                         pageSize: { doc.page(at: $0 - 1)?.bounds(for: .mediaBox).size }),
              let page = doc.page(at: n - 1), let first = found.first else { say(String(localized: "Line \(line) is not in this PDF", comment: "A source line SyncTeX does not place in the PDF")); return }
        let h = page.bounds(for: .mediaBox).height
        let rects = found.map { CGRect(x: $0.minX, y: h - $0.maxY, width: $0.width, height: $0.height) }   // the page's own points
        placed = true
        // left where it is when already in view, as Skim and Sioyek do
        let target = CGRect(x: first.minX, y: h - first.maxY, width: first.width, height: first.height)
        if !pdf.inView(target, on: page) { pdf.markJump(); pdf.reveal(target, on: page) }
        let marks = rects.filter { $0.height > 0 }.map { r -> PDFAnnotation in
            let m = PDFAnnotation(bounds: r.insetBy(dx: -3, dy: -1), forType: .highlight, withProperties: nil); m.color = Look.mark; m.userName = Marks.flash; return m
        }
        marks.forEach(page.addAnnotation)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { marks.forEach(page.removeAnnotation) }
    }

    /// Any case, accent or width, as Capsule's editor finds. By PDFKit's own search as it goes (beginFindString):
    /// findString holds the window 1.4 s on "e" in a 550-page PDF.
    func find(_ q: String) {
        guard let doc = pdf.document else { return }
        if doc.isFinding { doc.cancelFindString() }
        seeking = nil; found = []; wentToMatch = false
        pdf.clearSearch(); pdf.matchAt = -1
        contents.results.reload([], in: doc)
        guard !q.isEmpty else { contents.seeking = false; contents.showEmpty(); onFound?(); return }
        seeking = q; contents.seeking = true; contents.showEmpty(); onFound?()
        doc.beginFindString(q, withOptions: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive])
    }
    /// The words a search is still finding, nil when none is.
    private(set) var seeking: String?
    private var found: [PDFSelection] = [], flushing = false, wentToMatch = false
    private func flushSoon() {
        guard !flushing else { return }
        flushing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.flush() }
    }
    private func flush() {
        flushing = false
        guard !found.isEmpty, let doc = pdf.document else { return }
        let batch = found, from = pdf.matches.count; found = []
        pdf.addMatches(batch)
        if contents.results.count < ResultList.most { contents.results.reload(pdf.matches, in: doc); contents.results.choose(pdf.matchAt) }
        if !wentToMatch, let i = batch.firstIndex(where: belowTop) { wentToMatch = true; pdf.matchAt = from + i - 1; pdf.step(1) }
        else { onFound?() }
    }
    private func foundAll() {
        contents.seeking = false; contents.showEmpty()
        if !wentToMatch {
            wentToMatch = true
            if pdf.matches.isEmpty { pdf.setCurrentSelection(nil, animate: false) } else { pdf.matchAt = -1; pdf.step(1); return }
        }
        onFound?()
    }
    private func belowTop(_ m: PDFSelection) -> Bool {
        guard let p = m.pages.first, let s = pdf.scroller, let d = s.documentView else { return false }
        return s.depths(of: d.convert(pdf.convert(m.bounds(for: p), from: p), from: pdf)).top >= s.topDepth
    }
    func endFind() {
        if let doc = pdf.document, doc.isFinding { doc.cancelFindString() }
        seeking = nil; found = []
        pdf.clearSearch(); contents.results.reload([], in: nil); contents.seeking = false; contents.showEmpty(); onFound?()
    }
    func goToMatch(_ i: Int) { guard i >= 0, i < pdf.matches.count else { return }; pdf.matchAt = i - 1; pdf.step(1) }
}

/// A depth: how far down from the document's top, in the page's points, on every macOS. macOS 27's PDFKit flips its
/// document view and macOS 26's does not (measured in a 26.6 VM); depth(_:) alone asks which.
extension NSScrollView {
    /// A y of the document view's as a depth, and a depth as that y: the turn is its own inverse.
    func depth(_ y: CGFloat) -> CGFloat {
        guard let d = documentView else { return y }
        return d.isFlipped ? y : d.frame.height - y
    }
    /// A rect in the document view's coordinates, as the depths of its top and foot.
    func depths(of r: NSRect) -> (top: CGFloat, foot: CGFloat) {
        let a = depth(r.minY), b = depth(r.maxY)
        return (min(a, b), max(a, b))
    }
    /// The depth of the window's top edge with the clip at `origin`.
    func topDepth(at origin: NSPoint) -> CGFloat { depths(of: NSRect(origin: origin, size: contentView.bounds.size)).top }
    var topDepth: CGFloat { topDepth(at: contentView.bounds.origin) }
    /// The clip's origin that puts the window's top edge at depth `d`.
    func origin(x: CGFloat, topDepth d: CGFloat) -> NSPoint { NSPoint(x: x, y: min(depth(d), depth(d + contentView.bounds.height))) }
    /// Down by `dy` of the page's points, up for negative, kept in the document.
    func scrollDown(_ dy: CGFloat) {
        let clip = contentView
        clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: origin(x: clip.bounds.origin.x, topDepth: topDepth + dy), size: clip.bounds.size)).origin)
        reflectScrolledClipView(clip)
    }
}
