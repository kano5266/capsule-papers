// Diff: the build before and the build now in two views, as a code editor shows a diff; what changed, BuildDiff.swift.
// The colours are Slides' source diff's. The marks go on copies of the builds, never on the file.
import AppKit
import IOSurface
import PDFKit
import SwiftUI
import ProofCore

// ---------- the two sides ----------

final class DiffSide: PDFView {
    weak var diff: DiffView?
    override var acceptsFirstResponder: Bool { true }
    var scroller: NSScrollView? {
        func find(_ v: NSView) -> NSScrollView? { if let s = v as? NSScrollView { return s }; for c in v.subviews { if let s = find(c) { return s } }; return nil }
        return find(self)
    }
    override func keyDown(with e: NSEvent) { if diff?.key(e, on: self) != true { super.keyDown(with: e) } }
    /// PDFKit's own Cmd+= Cmd+- Cmd+0 would zoom this side alone
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard window?.firstResponder === self, e.modifierFlags.intersection([.command, .control, .option]) == .command,
              let k = e.charactersIgnoringModifiers, ["=", "+", "-", "0"].contains(k) else { return super.performKeyEquivalent(with: e) }
        diff?.zoom(k == "0" ? nil : k == "-" ? 1 / 1.25 : 1.25); return true
    }
}

@MainActor final class DiffModel: ObservableObject {
    @Published var step = 0
    @Published var count = 0
    @Published var row = false   // side by side
    @Published var linked = true
    @Published var pinned: String?   // the time of the build pinned, or none: the previous build
    @Published var working = false   // comparing
    @Published var shown = false
    @Published var landed = false
    var act: (DiffAction) -> Void = { _ in }
}
enum DiffAction { case step(Int), arrange, link, choose, previous, pin, hide }

final class DiffView: NSView {
    weak var reader: Reader?
    let before = DiffSide(), now = DiffSide()
    let rule = NSView()
    let model = DiffModel()
    private lazy var names: NSHostingView<AnyView> = host(AnyView(DiffNames(model: model, side: 0).modifier(TintedGlassRoot())))
    private lazy var namesNow: NSHostingView<AnyView> = host(AnyView(DiffNames(model: model, side: 1).modifier(TintedGlassRoot())))
    private lazy var bar: NSHostingView<AnyView> = host(AnyView(DiffBar(model: model).modifier(TintedGlassRoot())))
    /// never in the window: a host sized by what it shows would shrink to nothing as its glass is taken away
    private lazy var sizers = (names: host(AnyView(DiffNames(model: model, side: 0, always: true).modifier(TintedGlassRoot()))),
                               namesNow: host(AnyView(DiffNames(model: model, side: 1, always: true).modifier(TintedGlassRoot()))),
                               bar: host(AnyView(DiffBar(model: model, always: true).modifier(TintedGlassRoot()))))
    private(set) var result = BuildDiff.Result()
    private var zoomBy: CGFloat = 1   // over the page fitted to a side's width
    private var chosenRow: Bool?
    private var row: Bool?
    private var settling: DispatchWorkItem?
    private var syncing = false   // a side being scrolled by the diff itself: not followed
    private var jumps: [(before: NSPoint, now: NSPoint, step: Int)] = []
    private var pending: Character?   // ] or [ waiting for its c
    /* the band: the gap Proof leaves between its pages, so the divider reads as one more page break */
    static let band: CGFloat = 8, line: CGFloat = 0.4, end: CGFloat = 24, ruleWidth: CGFloat = 2, foot: CGFloat = 56
    /// the corners macOS 27's window's: continuous 16 (measured against 16, 18, 20 and 26: within half a point of 16)
    let washes = (before: WashView(), now: WashView())
    /// AppKit's own backing layer takes no implicit action; a layer handed to the view (view.layer =...) keeps Core
    /// Animation's, and fades for a quarter second as it shows or hides
    final class WashView: NSView {
        override func makeBackingLayer() -> CALayer { CAGradientLayer() }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
    }
    static let panelRadius: CGFloat = 16
    /// the system's under-page grey, Preview's round its pages, the washes' shapes cut out of it so each lies on the
    /// window's own ground
    final class GroundView: NSView {
        override func makeBackingLayer() -> CALayer { CAShapeLayer() }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        var shape: CAShapeLayer? { layer as? CAShapeLayer }
    }
    let ground = GroundView()
    /// a size and a corner of 0.01 at least, so every shape has the same 18 pieces and the ground's path can animate
    /// from one to another
    private static func hole(_ r: CGRect, _ corner: CGFloat) -> CGPath {
        RoundedRectangle(cornerRadius: max(0.01, corner), style: .continuous)
            .path(in: CGRect(x: r.minX, y: r.minY, width: max(0.01, r.width), height: max(0.01, r.height))).cgPath
    }
    private func groundPath(_ holes: [(CGRect, CGFloat)]) -> CGPath {
        let p = CGMutablePath()
        p.addRect(bounds.insetBy(dx: -2, dy: -2))
        for (r, c) in holes { p.addPath(Self.hole(r, c)) }
        return p
    }
    private func groundAtRest() {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        ground.shape?.path = groundPath([(washes.before.frame, Self.panelRadius), (washes.now.frame, Self.panelRadius)])
    }
    private func tintGround() {
        var c = NSColor.gray.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance { c = NSColor.underPageBackgroundColor.cgColor }
        CATransaction.begin(); CATransaction.setDisableActions(true); ground.shape?.fillColor = c; CATransaction.commit()
    }
    private func windowWash(_ on: Bool) {
        reader?.onWash?(on)
        ground.isHidden = on
    }
    private func washColours(_ k: Int) -> [CGColor] {
        let night = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return AppColour.chosen().washColours(night: night).map { $0.0.cgColor }
    }
    private func paint(_ l: CAGradientLayer, _ k: Int) {
        /* no implicit fade: a bare layer animates a change for a quarter second */
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        let c = washColours(k)
        if (l.colors as? [CGColor]) != c { l.colors = c }
        l.locations = [0, 0.6, 1]
        l.startPoint = CGPoint(x: 0, y: 1); l.endPoint = CGPoint(x: 1, y: 0)
        l.cornerRadius = Self.panelRadius; l.cornerCurve = .continuous; l.masksToBounds = true
    }
    private func showWashes(_ on: Bool) {
        for (k, w) in [washes.before, washes.now].enumerated() { if let l = w.layer as? CAGradientLayer { paint(l, k) }; w.isHidden = !on }
    }
    static let written = NSColor(srgbRed: 0xb0 / 255.0, green: 0xe4 / 255.0, blue: 0xc6 / 255.0, alpha: 1)   // Capsule's green accent
    static let taken = NSColor(srgbRed: 0xf3 / 255.0, green: 0xca / 255.0, blue: 0xd9 / 255.0, alpha: 1)   // the pink accent
    static let takenPen = NSColor(srgbRed: 0xf5 / 255.0, green: 0x3d / 255.0, blue: 0x81 / 255.0, alpha: 1)   // the pink's pen

    init() {
        super.init(frame: .zero)
        /* layer-backed from the start: a diff just made can have no layer yet, and its first flight then ends at once */
        wantsLayer = true
        for s in [before, now] {
            s.diff = self
            s.displayMode = .singlePageContinuous; s.displayDirection = .vertical; s.displaysPageBreaks = true
            s.autoScales = false
            s.backgroundColor = .clear
            s.pageBreakMargins = NSEdgeInsets(top: 0, left: 0, bottom: 8, right: 0)
            addSubview(s)
        }
        rule.wantsLayer = true; rule.layer?.cornerRadius = Self.ruleWidth / 2
        addSubview(rule)
        for (w, s) in [(washes.before, before), (washes.now, now)] {
            w.wantsLayer = true; w.isHidden = true
            addSubview(w, positioned: .below, relativeTo: s)
        }
        for s in [before, now] { s.wantsLayer = true; s.layer?.cornerRadius = Self.panelRadius; s.layer?.cornerCurve = .continuous; s.layer?.masksToBounds = true }
        ground.wantsLayer = true; ground.isHidden = true; ground.autoresizingMask = [.width, .height]; ground.frame = bounds
        ground.shape?.fillRule = .evenOdd
        addSubview(ground, positioned: .below, relativeTo: subviews.first)
        tintGround()
        deck.wantsLayer = true; deck.autoresizingMask = [.width, .height]; deck.frame = bounds
        addSubview(deck)
        addSubview(names); addSubview(namesNow); addSubview(bar)
        for p in pills { addSubview(p) }
        model.act = { [weak self] a in self?.act(a) }
        /* hidden until present(): made visible, its empty sides would reach the screen while the opening's pictures are
           drawn */
        isHidden = true
        DispatchQueue.main.async { [weak self] in self?.clearGrounds() }
        magnifyWatch = NSEvent.addLocalMonitorForEvents(matching: .magnify) { [weak self] e in
            if let self, e.window === self.window { self.handOn(e, at: self.convert(e.locationInWindow, from: nil)) }
            return e
        }
    }
    isolated deinit { if let m = magnifyWatch { NSEvent.removeMonitor(m) } }
    required init?(coder: NSCoder) { fatalError("the diff is made in code") }
    private func host(_ v: AnyView) -> NSHostingView<AnyView> {
        let h = NSHostingView(rootView: v); h.sizingOptions = [.intrinsicContentSize]; h.safeAreaRegions = []; return h
    }
    override func hitTest(_ p: NSPoint) -> NSView? { isHidden || !model.shown ? nil : super.hitTest(p) }

   // ---------- each side's page and zoom ----------

    /// a pill each, since the sides' pages differ after a reflow and their zooms may
    private lazy var pills: [PagePill] = (0..<2).map { _ in PagePill(alignment: .bottomTrailing, minWidth: 56) }
    private func placeBadges() {
        let h = PagePill.height, m: CGFloat = 12, e = PagePill.margin
        for k in 0..<2 {
            let side = k == 0 ? before : now
            let left = row == true && k == 0
            if pills[k].model.alignment != (left ? .bottomLeading : .bottomTrailing) { pills[k].model.alignment = left ? .bottomLeading : .bottomTrailing }
            let y: CGFloat = row == true ? 13 : (k == 0 ? side.frame.minY + m : 13)
            pills[k].frame = NSRect(x: side.frame.minX + m - e, y: y - e, width: max(0, side.frame.width - 2 * m) + 2 * e, height: h + 2 * e)
        }
    }
    private func badge(_ k: Int, _ text: String, _ kind: PagePill.Kind, for seconds: Double) {
        guard showing, moving.isEmpty else { return }
        placeBadges()
        pills[k].show(text, kind, for: seconds)
    }
    private func pageMoved(_ s: DiffSide) {
        let k = s === before ? 0 : 1
        guard let d = s.document, let p = place(of: s) else { return }
        badge(k, "\(min(d.pageCount, max(1, Int(p.rounded(.down)) + 1))) / \(d.pageCount)", .place, for: 1.0)
    }
    private func zoomShown() {
        for (k, s) in [before, now].enumerated() {
            badge(k, "\(Int((s.scaleFactor * 100).rounded()))%", .zoom, for: 1.2)
        }
    }
    private var zoomWatches: [ObjectIdentifier: ZoomWatch] = [:]
    private func isPinching(_ s: PDFView) -> Bool { zoomWatches[ObjectIdentifier(s)]?.pinching == true }
    private func zoomsSeen() { zoomWatches.values.forEach { $0.seen() } }
    private var settleZoom: DispatchWorkItem?
    private func zoomed(from s: DiffSide) {
        guard now.document != nil else { return }
        let other = s === now ? before : now, otherOwn = place(of: other)
        /* the scroll view's magnification: PDFKit's scale lags it for a moment after a pinch (Apple's NSScrollView.h:
           past the limits the magnification springs back after the gesture's end) */
        let z = Self.scrollView(s)?.magnification ?? s.scaleFactor
        syncing = true
        if abs(other.scaleFactor - z) > 0.001 { other.scaleFactor = z }
        zoomBy = z / max(0.01, fitted)
        syncing = false
        zoomsSeen()
        if model.linked { align(from: s) } else if let otherOwn { setPlace(other, otherOwn); centre(other) }
        zoomShown()
    }
    private func mirrorZoom(from s: DiffSide) {
        let other = s === now ? before : now
        guard let a = Self.scrollView(s), let b = Self.scrollView(other), abs(a.magnification - b.magnification) > 0.0005 else { return }
        let at = b.contentView.convert(NSPoint(x: other.bounds.midX, y: lineY(other)), from: other)
        let was = syncing; syncing = true
        b.setMagnification(a.magnification, centeredAt: at)
        syncing = was
        zoomWatches[ObjectIdentifier(other)]?.seen()
        let k = other === before ? 0 : 1
        badge(k, "\(Int((b.magnification * 100).rounded()))%", .zoom, for: 1.2)
    }
    /// Inside a gesture a scroll view's magnification scales the tiles PDFKit has drawn, drawn again once at its end;
    /// outside one PDFKit throws its tiles away at every change, and on a fast pinch a side is empty for a frame. So
    /// the pinch's start and end are handed to the other side too.
    private var handed = Set<ObjectIdentifier>()   // scroll views given a pinch's start by the diff, until their gesture ends
    private var handedTo: NSScrollView?
    private var magnifyWatch: Any?
    private func handOn(_ e: NSEvent, at p: NSPoint) {
        guard showing else { return }
        switch e.phase {
        case .began:
            guard let s = [before, now].first(where: { $0.frame.contains(p) }), let o = Self.scrollView(s === now ? before : now) else { return }
            handedTo = o; handed.insert(ObjectIdentifier(o))
            let was = syncing; syncing = true; o.magnify(with: e); syncing = was
        case .ended, .cancelled:
            guard let o = handedTo else { return }
            handedTo = nil
            let was = syncing; syncing = true; o.magnify(with: e); syncing = was
        default: break
        }
    }
    func hideBadges() { for p in pills { p.close(animated: false) } }

    var showing: Bool { !isHidden && model.shown }
    /// Capsule's pages never fade: the pages cut in.
    func present() {
        hiding?.cancel(); hiding = nil
        for l in moving { l.removeFromSuperlayer() }; moving = []
        isHidden = false
        for v in [before, now] as [NSView] { v.isHidden = false; v.alphaValue = 1; v.wantsLayer = true }
        reader?.pdf.alphaValue = 1   // a close cut short by this opening left it veiled
        DispatchQueue.main.async { [weak self] in withAnimation(MarkBar.motion(true)) { self?.model.shown = true } }
    }

    /// PDFKit makes its scroll view a turn later.
    private var watched = Set<ObjectIdentifier>()
    private func clearGrounds() {
        for s in [before, now] {
            guard let sv = s.scroller else { DispatchQueue.main.async { [weak self] in self?.clearGrounds() }; return }
            sv.drawsBackground = false; sv.backgroundColor = .clear; sv.contentView.drawsBackground = false; sv.contentView.backgroundColor = .clear
            sv.automaticallyAdjustsContentInsets = false
            let clip = sv.contentView
            guard !watched.contains(ObjectIdentifier(clip)) else { continue }
            watched.insert(ObjectIdentifier(clip))
            clip.postsBoundsChangedNotifications = true
            // PDFKit's scale notification may miss a two-finger pinch: those come through the watches below
            NotificationCenter.default.addObserver(forName: .PDFViewScaleChanged, object: s, queue: nil) { [weak self, weak s] _ in
                guard let self, let s, !self.syncing, !self.isPinching(s),
                      !self.handed.contains(ObjectIdentifier(Self.scrollView(s) ?? s)) else { return }
                self.zoomed(from: s)
            }
            zoomWatches[ObjectIdentifier(s)] = ZoomWatch(sv, mine: { [weak self] n, start in
                guard let self else { return false }
                let o = ObjectIdentifier(n.object as AnyObject)
                return start ? !self.handed.contains(o) : self.handed.remove(o) == nil
            }, ended: { [weak self, weak s] in
                /* a turn later: PDFKit takes the pinch's live magnification into its scale after the gesture (YoPDF's
                   reader, github.com/basicv8vc/YoPDF/pull/34: PDFKit's own scroll view magnifies while the fingers
                   move) */
                DispatchQueue.main.async { [weak self, weak s] in if let s { self?.zoomed(from: s) } }
            })
            NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: nil) { [weak self, weak s] _ in
                guard let self, let s else { return }
                PageCorners.apply(to: s.documentView)
                if self.isPinching(s) {
                    let k = s === self.before ? 0 : 1, z = Self.scrollView(s)?.magnification ?? s.scaleFactor
                    self.badge(k, "\(Int((z * 100).rounded()))%", .zoom, for: 1.2)
                    self.mirrorZoom(from: s)
                    self.follow(from: s)
                } else if !self.syncing, let z = self.zoomWatches[ObjectIdentifier(s)]?.change(scale: s.scaleFactor) {
                    /* a gesture PDFKit takes itself */
                    let k = s === self.before ? 0 : 1
                    self.badge(k, "\(Int((z * 100).rounded()))%", .zoom, for: 1.2)
                    self.settleZoom?.cancel()
                    let work = DispatchWorkItem { [weak self, weak s] in if let s { self?.zoomed(from: s) } }
                    self.settleZoom = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
                } else if !self.syncing { self.follow(from: s); self.pageMoved(s); if self.model.linked { self.pageMoved(s === self.now ? self.before : self.now) } }
            }
        }
        needsLayout = true
    }

   // ---------- shown ----------

    /// `opening`: shown from the page, which is left as it is until the comparison is done.
    func show(before old: Data, now new: Data, pinned: String?, keepPlace: Bool, opening: Bool = false, ready: BuildDiff.Result? = nil) {
        model.pinned = pinned
        model.working = true
        if opening {
            self.opening = true
        }
        let place = keepPlace ? self.place(of: now) : nil
        /* a turn later: a diff made just now has no size until laid out, and its sides' scroll views come a turn after
           their documents */
        if let ready {
            DispatchQueue.main.async { [weak self] in self?.superview?.layoutSubtreeIfNeeded(); self?.apply(ready, before: old, now: new, place: place) }
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let a = PDFDocument(data: old), let b = PDFDocument(data: new) else { return }
            let r = BuildDiff.compare(before: a, now: b)
            DispatchQueue.main.async { self?.apply(r, before: old, now: new, place: place) }
        }
    }
    private(set) var opening = false
    private func apply(_ r: BuildDiff.Result, before old: Data, now new: Data, place: DiffPlace?) {
        guard let a = PDFDocument(data: old), let b = PDFDocument(data: new) else { return }
        superview?.layoutSubtreeIfNeeded()
        result = r
        for c in r.changes {
            mark(a, c.before, Self.taken)
            mark(b, c.now, Self.written)
            if let (p, rect) = c.caret, let page = b.page(at: p) {
                let bar = PDFAnnotation(bounds: rect, forType: .square, withProperties: nil)
                bar.color = Self.takenPen; bar.interiorColor = Self.takenPen
                let edge = PDFBorder(); edge.lineWidth = 0; bar.border = edge
                bar.contents = c.gone   // PDFKit shows it under the pointer
                page.addAnnotation(bar)
            }
        }
        syncing = true; defer { syncing = false }
        DocumentAnalysis.set(before, for: nil); DocumentAnalysis.set(now, for: nil)   // builds: text of their own
        before.document = a; now.document = b
        let filters = reader?.pdf.contentFilters ?? []   // Dark Page, as the reader shows it
        before.contentFilters = filters; now.contentFilters = filters
        corners()
        model.count = r.changes.count; model.working = false
        jumps = []; model.step = 0
        row = nil; layoutNow()
        syncing = false
        if opening, let rd = reader, let here = self.place(of: rd.pdf) {
            opening = false
            zoomBy = rd.pdf.autoScales ? 1 : min(6, max(0.4, rd.pdf.scaleFactor / max(0.01, fitted)))
            scale()
            setPlace(now, here); centre(now); align(from: now)
            open(from: rd); keys()
        } else if opening {
            opening = false; present(); reader?.pdf.isHidden = true; windowWash(false); showWashes(true); divider(true, animated: false)
            if !r.changes.isEmpty { go(1, record: false) }
        } else if let place { setPlace(now, place); align(from: now) } else if !r.changes.isEmpty { go(1, record: false) } else { setPlace(now, 0); setPlace(before, 0) }
    }

   // ---------- shown and hidden: the page moved ----------

    /// As Slides' page diff moves its pages, on its spring. Moved, never resized: a PDFKit view resized each frame lays
    /// out and draws again, which lags, so each side flies as a picture drawn from its PDF (a view's own picture draws
    /// PDFKit's pages blank). A cut where the Mac reduces motion, or the pages are inverted (the pictures are drawn
    /// plain).
    private var moving: [CALayer] = []
    private var flight = 0   // the flight under way: only its own ending runs
    private var stillMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || (reader?.inverted ?? false) }
    private struct Flight { let pic: IOSurface; let at: (start: CGRect, end: CGRect); let clip: (start: CGRect, end: CGRect); var side = 1; var corners: (CGFloat, CGFloat) = (0, DiffView.panelRadius) }
    private func open(from rd: Reader) {
        /* the pictures drawn first: drawing them lays PDFKit out, which puts a frame on the screen */
        let flown = stillMotion ? nil : flights(page: rd.pdf, opening: true)
        present()
        guard let (n, b) = flown else { rd.pdf.isHidden = true; windowWash(false); showWashes(true); divider(true, animated: false); return }
        rd.pdf.isHidden = true
        veil(now, true); veil(before, true); showWashes(false)
        windowWash(false)
        divider(false, animated: false)
        fly([b, n], forward: true) { [weak self] in
            self?.showWashes(true); if let s = self { s.veil(s.now, false); s.veil(s.before, false) }; self?.divider(true); self?.keys() }
    }
    private func divider(_ on: Bool, animated: Bool = true) {
        rule.isHidden = true
        guard model.landed != on else { return }
        if animated { withAnimation(MarkBar.motion(on)) { model.landed = on } } else { var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { model.landed = on } }
    }
    private var hiding: DispatchWorkItem?
    func dismiss() {
        hideBadges()
        divider(false)
        withAnimation(MarkBar.motion(false)) { model.shown = false }
        guard let rd = reader else { finish(); return }
        if let p = place(of: now) { rd.pdf.isHidden = false; setPlace(rd.pdf, p); rd.pdf.isHidden = true }
        guard !stillMotion, let (n, b) = flights(page: rd.pdf, opening: false) else { finish(); return }
        now.isHidden = true; before.isHidden = true; showWashes(false)
        veil(rd.pdf, true)
        fly([b, n], forward: false) { [weak self] in self?.finish() }
    }
    private func finish() {
        for v in [before, now, rule] as [NSView] { v.isHidden = true }
        showWashes(false)
        if let rd = reader {
            windowWash(true)
            veil(rd.pdf, false)
            /* PDFKit makes no page views for a view hidden while it moves: laid out and drawn again, or the page comes
               back blank */
            rd.pdf.layoutDocumentView()
            if let sv = Self.scrollView(rd.pdf) { let o = sv.contentView.bounds.origin; sv.contentView.scroll(to: o); sv.reflectScrolledClipView(sv.contentView) }
            rd.pdf.needsDisplay = true; rd.pdf.displayIfNeeded()
        }
        hiding?.cancel(); hiding = nil
        for l in moving { l.removeFromSuperlayer() }; moving = []
        isHidden = true
        reader?.backToPage()
    }
    private func flights(page: PDFView, opening: Bool) -> (Flight, Flight)? {
        guard let line = anchor(page, page), let n = anchor(now, page), let bf = anchor(before, page, mapped: true),
              page.scaleFactor > 0, now.scaleFactor > 0, before.scaleFactor > 0 else { return nil }
        let W = bounds, isRow = row == true
        func onPage(_ r: CGRect, _ a: NSPoint, _ s: CGFloat) -> CGRect {
            CGRect(x: line.x + (r.minX - a.x) * s, y: line.y + (r.minY - a.y) * s, width: r.width * s, height: r.height * s)
        }
        func room(_ side: DiffSide, _ a: NSPoint, _ s: CGFloat) -> CGRect {
            CGRect(x: a.x + (W.minX - line.x) / s, y: a.y + (W.minY - line.y) / s, width: W.width / s, height: W.height / s).union(side.frame)
        }
        let sn = page.scaleFactor / now.scaleFactor, sb = page.scaleFactor / before.scaleFactor
        let rn = room(now, n, sn), rb = room(before, bf, sb)
        guard let pn = picture(of: now, region: rn, sharp: sn), let pb = picture(of: before, region: rb, sharp: sb) else { return nil }
        let nowClip = (start: W, end: now.frame)
        let beforeClip: (start: CGRect, end: CGRect) = isRow
            ? (CGRect(x: W.minX, y: before.frame.minY, width: 0, height: before.frame.height), before.frame)
            : (CGRect(x: before.frame.minX, y: W.maxY, width: before.frame.width, height: 0), before.frame)
        let fn = Flight(pic: pn, at: (onPage(rn, n, sn), rn), clip: nowClip)
        let fb = Flight(pic: pb, at: (onPage(rb, bf, sb), rb), clip: beforeClip, side: 0)
        return (fn, fb)
    }
    /// in the diff's points; `mapped`: the place Now has there, through the links
    private func anchor(_ side: PDFView, _ page: PDFView, mapped: Bool = false) -> NSPoint? {
        guard var p = place(of: page) else { return nil }
        if mapped { p = BuildDiff.map(p, result.links, fromNow: true) }
        return point(side, p)
    }
    /// in the diff's points
    private func point(_ side: PDFView, _ p: DiffPlace) -> NSPoint? {
        guard let d = side.document, d.pageCount > 0 else { return nil }
        let i = min(d.pageCount - 1, max(0, Int(p.rounded(.down)))), frac = CGFloat(p - Double(i))
        guard let pg = d.page(at: i) else { return nil }
        let box = pg.bounds(for: .cropBox)
        side.layoutDocumentView()
        return convert(side.convert(NSPoint(x: box.midX, y: box.maxY - frac * box.height), from: pg), from: side)
    }
    /// `region` in the diff's points; `sharp`: drawn that much finer. An IOSurface, not a CGImage: a CGImage is copied
    /// to the window server when its layer is first shown, two of a window's size taking a frame or two (CALayer's
    /// contents: "typically a CGImageRef or an IOSurfaceRef").
    private func picture(of side: PDFView, region: CGRect, sharp: CGFloat) -> IOSurface? {
        guard let d = side.document, let w = window, region.width > 1, region.height > 1 else { return nil }
        let scale = w.backingScaleFactor * max(1, sharp)
        let pw = Int(region.width * scale), ph = Int(region.height * scale), space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let surface = IOSurface(properties: [.width: pw, .height: ph, .bytesPerElement: 4, .pixelFormat: 0x42475241 /* BGRA */]) else { return nil }
        surface.lock(options: [], seed: nil); defer { surface.unlock(options: [], seed: nil) }
        if let tag = space.copyPropertyList() { IOSurfaceSetValue(surface, kIOSurfaceColorSpace, tag) }
        guard let ctx = CGContext(data: surface.baseAddress, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: surface.bytesPerRow, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.clear(CGRect(x: 0, y: 0, width: pw, height: ph))   // a new surface's memory is not cleared
        ctx.scaleBy(x: scale, y: scale); ctx.translateBy(x: -region.minX, y: -region.minY)
        side.layoutDocumentView()
        for i in 0..<d.pageCount {
            guard let p = d.page(at: i) else { continue }
            let box = p.bounds(for: .cropBox), r = convert(side.convert(box, from: p), from: side)
            guard r.intersects(region) else { continue }
            let radius = PageCorners.radius * r.width / max(1, box.width)
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)); ctx.clip()
            ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(r)
            ctx.translateBy(x: r.minX, y: r.minY); ctx.scaleBy(x: r.width / box.width, y: r.height / box.height); ctx.translateBy(x: -box.minX, y: -box.minY)
            p.draw(with: .cropBox, to: ctx)
            ctx.restoreGState()
        }
        return surface
    }
    /// The spring Slides' diff moves its pages on.
    private func spring(_ key: String, _ from: Any, _ to: Any) -> CASpringAnimation {
        let a = CASpringAnimation(perceptualDuration: 0.45 * MarkBar.slow, bounce: 0.12)
        a.keyPath = key; a.fromValue = from; a.toValue = to; a.duration = a.settlingDuration
        return a
    }
    /// A hidden PDFKit view draws nothing: a view a flight covers is kept drawing at no opacity, so its pages are there
    /// when the pictures go.
    private func veil(_ v: NSView, _ on: Bool) { v.isHidden = false; v.alphaValue = on ? 0 : 1 }
    /// A view of its own for the flights' layers: laid in the diff's own layer they are no view's, and AppKit puts them
    /// under every view's layer a turn later.
    final class FlightDeck: NSView { override func hitTest(_ p: NSPoint) -> NSView? { nil } }
    private let deck = FlightDeck()
    private func fly(_ flights: [Flight], forward: Bool, done: @escaping () -> Void) {
        guard let root = deck.layer else { done(); return }
        for l in moving { l.removeFromSuperlayer() }; moving = []
        let rel = { (r: CGRect, o: CGRect) in r.offsetBy(dx: -o.minX, dy: -o.minY) }
        let mid = { (r: CGRect) in NSValue(point: NSPoint(x: r.midX, y: r.midY)) }, size = { (r: CGRect) in NSValue(rect: CGRect(origin: .zero, size: r.size)) }
        let scale = window?.backingScaleFactor ?? 2
        var made: [(CALayer, CALayer, Flight)] = []
        /* one transaction: made in one and moved in the next, the window server draws a frame between them with the
           pictures still */
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for f in flights {   // in order: the first lowest (Before under Now)
            let c = CAGradientLayer(), p = CALayer()
            paint(c, f.side)
            p.contents = f.pic; p.contentsGravity = .resize; p.contentsScale = scale
            c.addSublayer(p)
            root.addSublayer(c)
            let clip = forward ? f.clip.end : f.clip.start, at = forward ? f.at.end : f.at.start
            c.frame = clip; p.frame = rel(at, clip); c.cornerRadius = forward ? f.corners.1 : f.corners.0
            made.append((c, p, f)); moving.append(c)
        }
        let holes = { (end: Bool) in flights.sorted { $0.side < $1.side }.map { f in (end == forward ? f.clip.end : f.clip.start, end == forward ? f.corners.1 : f.corners.0) } }
        if let g = ground.shape {
            let (p0, p1) = (groundPath(holes(false)), groundPath(holes(true)))
            g.path = p1; g.add(spring("path", p0, p1), forKey: "move")
        }
        let mine = moving
        flight += 1; let this = flight
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.flight == this else { return }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            done()
            if self.moving.first === mine.first { for l in mine { l.removeFromSuperlayer() }; self.moving = [] }
            CATransaction.commit()
        }
        for (c, p, f) in made {
            let (c0, c1) = forward ? (f.clip.start, f.clip.end) : (f.clip.end, f.clip.start)
            let (a0, a1) = forward ? (f.at.start, f.at.end) : (f.at.end, f.at.start)
            c.add(spring("position", mid(c0), mid(c1)), forKey: "move"); c.add(spring("bounds", size(c0), size(c1)), forKey: "size")
            c.add(spring("cornerRadius", forward ? f.corners.0 : f.corners.1, forward ? f.corners.1 : f.corners.0), forKey: "corners")
            p.add(spring("position", mid(rel(a0, c0)), mid(rel(a1, c1))), forKey: "move"); p.add(spring("bounds", size(a0), size(a1)), forKey: "size")
        }
        CATransaction.commit()
    }
    private func mark(_ doc: PDFDocument, _ rects: [Int: [CGRect]], _ colour: NSColor) {
        for (p, rs) in rects {
            guard let page = doc.page(at: p) else { continue }
            for r in rs {
                let box = r.insetBy(dx: -1, dy: -1)
                let a = PDFAnnotation(bounds: box, forType: .highlight, withProperties: nil)
                a.quadrilateralPoints = [NSValue(point: NSPoint(x: 0, y: box.height)), NSValue(point: NSPoint(x: box.width, y: box.height)),
                                         NSValue(point: NSPoint(x: 0, y: 0)), NSValue(point: NSPoint(x: box.width, y: 0))]
                a.color = colour
                page.addAnnotation(a)
            }
        }
    }
    func corners() {
        let round = PageCorners.radius > 0
        for s in [before, now] { s.pageShadowsEnabled = !round; PageCorners.apply(to: s.documentView) }
    }

   // ---------- laid out ----------

    override func layout() { super.layout(); layoutNow() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); tintRule(); tintGround() }
    private func tintRule() {
        var c = NSColor.black
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let night = self.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            c = night ? NSColor(white: 1, alpha: 0.24) : NSColor(srgbRed: 29 / 255.0, green: 29 / 255.0, blue: 31 / 255.0, alpha: 0.18)
        }
        rule.layer?.backgroundColor = c.cgColor
    }
    private var pageWidth: CGFloat { now.document?.page(at: 0)?.bounds(for: .cropBox).width ?? 612 }
    private func decide(width W: CGFloat, settled: Bool) -> Bool {
        if let c = chosenRow { return c }
        let s = ((W - Self.band) / 2) / pageWidth   // the page fitted to a half: its text at that share of its printed size
        guard let was = row else { return s >= 1.2 }
        guard settled else { return was }
        return was ? s >= 1.2 / 1.1 : s >= 1.2 * 1.1
    }
    override func setFrameSize(_ s: NSSize) {
        let changed = abs(s.width - frame.width) > 0.5 || abs(s.height - frame.height) > 0.5
        super.setFrameSize(s)
        guard changed, row != nil else { return }
        settling?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.layoutNow(settled: true) }
        settling = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }
    /// The sidebar's slide told to the sides as a live resize: outside one PDFKit begins its tiles again at every zoom,
    /// and on a dense page parts of a side go white for up to 190 ms (measured: 2 tiles drawn of 19); inside one it
    /// stretches its tiles and draws them again once, at the end. Never while the window is in one, which AppKit tells.
    private var lastRoom: (CGFloat, CGFloat)?, roomResize: DispatchWorkItem?
    private func roomChanged() {
        guard window?.inLiveResize != true else { return }
        func tell(_ v: NSView, _ on: Bool) { if on { v.viewWillStartLiveResize() } else { v.viewDidEndLiveResize() }; for c in v.subviews { tell(c, on) } }
        if roomResize == nil { for s in [before, now] { tell(s, true) } } else { roomResize?.cancel() }
        let end = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.roomResize = nil
            for s in [self.before, self.now] { tell(s, false) }
        }
        roomResize = end
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: end)
    }
    func layoutNow(settled: Bool = false) {
        let L = reader?.leftInset ?? 0, R = reader?.rightInset ?? 0
        if let r = lastRoom, row != nil, abs(r.0 - L) > 0.25 || abs(r.1 - R) > 0.25 {
            roomChanged()
        }
        lastRoom = (L, R)
        let W = bounds.width - L - R, H = bounds.height, band = Self.band, t = Self.ruleWidth
        guard W > 40, H > 40 else { return }
        let keep = row == nil ? nil : place(of: now), keepBefore = row == nil ? nil : place(of: before)
        let isRow = decide(width: W, settled: settled || row == nil)
        let turned = row != nil && row != isRow
        row = isRow; if model.row != isRow { model.row = isRow }
        let top = reader?.barInset ?? 0
        let ns = sizers.names.fittingSize, nn = sizers.namesNow.fittingSize
        if isRow {
            let w = (W - band) / 2
            before.frame = NSRect(x: L, y: 0, width: w, height: H); now.frame = NSRect(x: L + w + band, y: 0, width: w, height: H)
            rule.frame = NSRect(x: L + w + (band - t) / 2, y: Self.end, width: t, height: max(0, H - Self.end - 46))
            insets(before, top: top, bottom: Self.foot); insets(now, top: top, bottom: Self.foot)
        } else {
            let h = (H - band) / 2
            before.frame = NSRect(x: L, y: h + band, width: W, height: h); now.frame = NSRect(x: L, y: 0, width: W, height: h)
            rule.frame = NSRect(x: L + Self.end, y: h + (band - t) / 2, width: max(0, W - 2 * Self.end), height: t)
            insets(before, top: top, bottom: 0); insets(now, top: 0, bottom: Self.foot)
        }
        if isRow {
            names.frame = NSRect(x: before.frame.maxX - 11 - ns.width, y: before.frame.maxY - 11 - ns.height, width: ns.width, height: ns.height)
            namesNow.frame = NSRect(x: now.frame.minX + 11, y: now.frame.maxY - 11 - nn.height, width: nn.width, height: nn.height)
        } else {
            names.frame = NSRect(x: before.frame.midX - ns.width / 2, y: before.frame.minY + 11, width: ns.width, height: ns.height)
            namesNow.frame = NSRect(x: now.frame.midX - nn.width / 2, y: now.frame.maxY - 11 - nn.height, width: nn.width, height: nn.height)
        }
        // 12 from the foot, less the host's 4 of room for the glass's shadow
        let bs = sizers.bar.fittingSize
        bar.frame = NSRect(x: L + (W - bs.width) / 2, y: 8, width: bs.width, height: bs.height)
        washes.before.frame = before.frame; washes.now.frame = now.frame
        groundAtRest()
        deck.frame = bounds
        placeBadges()
        tintRule()
        scale()
        if let keep, turned || settled { setPlace(now, keep); centre(now); keepOther(keepBefore) }
    }
    private func insets(_ s: DiffSide, top: CGFloat, bottom: CGFloat) {
        guard let sv = s.scroller else { return }
        sv.automaticallyAdjustsContentInsets = false
        if abs(sv.contentInsets.top - top) > 0.5 || abs(sv.contentInsets.bottom - bottom) > 0.5 {
            sv.contentInsets = NSEdgeInsets(top: top, left: 0, bottom: bottom, right: 0)
            sv.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: -bottom, right: 0)
        }
    }
    private var fitted: CGFloat { now.frame.width / pageWidth }
    private func scale() {
        guard now.document != nil else { return }
        let fit = fitted * zoomBy
        let was = syncing; syncing = true; defer { syncing = was }
        for s in [before, now] where abs(s.scaleFactor - fit) > 0.001 { s.scaleFactor = fit; centre(s) }
        zoomsSeen()
    }
    private func centre(_ s: DiffSide) {
        guard let sv = s.scroller, let doc = sv.documentView, let page = s.document?.page(at: 0) else { return }
        s.layoutDocumentView()
        let box = page.bounds(for: .cropBox)
        let mid = result.column.map { ($0.minX + $0.maxX) / 2 } ?? box.midX
        let inDoc = doc.convert(s.convert(NSPoint(x: mid, y: box.midY), from: page), from: s)
        let clip = sv.contentView
        var o = clip.bounds.origin
        o.x = inDoc.x - clip.bounds.width / 2
        let was = syncing; syncing = true; clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: o, size: clip.bounds.size)).origin); sv.reflectScrolledClipView(clip); syncing = was
    }

   // ---------- places: where a side is, and putting it somewhere ----------

    static func scrollView(_ v: NSView) -> NSScrollView? {
        if let s = v as? NSScrollView { return s }; for c in v.subviews { if let s = scrollView(c) { return s } }; return nil
    }
    private func lineY(_ s: PDFView) -> CGFloat {
        let ins = Self.scrollView(s)?.contentInsets ?? NSEdgeInsets()
        let seen = s.bounds.height - ins.top - ins.bottom
        return s.bounds.maxY - ins.top - Self.line * seen   // the view's own points, y up
    }
    func place(of s: PDFView) -> DiffPlace? {
        guard let d = s.document, d.pageCount > 0 else { return nil }
        let pt = NSPoint(x: s.bounds.midX, y: lineY(s))
        guard let page = s.page(for: pt, nearest: true) else { return nil }
        let p = s.convert(pt, to: page), box = page.bounds(for: .cropBox)
        return Double(d.index(for: page)) + Double(min(1.05, max(-0.05, (box.maxY - p.y) / max(1, box.height))))
    }
    func setPlace(_ s: PDFView, _ v: DiffPlace) {
        guard let d = s.document, d.pageCount > 0, let sv = Self.scrollView(s), let doc = sv.documentView else { return }
        /* not inside a pinch: a layout at every step has PDFKit throw its tiles away and draw the pages again */
        if !isPinching(s) && handedTo !== sv { s.layoutDocumentView() }
        let i = min(d.pageCount - 1, max(0, Int(v.rounded(.down)))), frac = CGFloat(v - Double(i))
        guard let page = d.page(at: i) else { return }
        let box = page.bounds(for: .cropBox)
        let at = s.convert(NSPoint(x: box.midX, y: box.maxY - frac * box.height), from: page)
        let target = doc.convert(at, from: s), line = doc.convert(NSPoint(x: at.x, y: lineY(s)), from: s)
        let clip = sv.contentView
        var o = clip.bounds.origin
        o.y += target.y - line.y
        let was = syncing; syncing = true; clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: o, size: clip.bounds.size)).origin); sv.reflectScrolledClipView(clip); syncing = was
    }
    private func keepOther(_ own: DiffPlace?) {
        if model.linked { align(from: now) } else if let own { setPlace(before, own); centre(before) }
    }
    func follow(from s: DiffSide) { if model.linked && !NSEvent.modifierFlags.contains(.option) { align(from: s) } }
    func align(from s: DiffSide) {
        guard let v = place(of: s) else { return }
        let other = s === now ? before : now
        setPlace(other, BuildDiff.map(v, result.links, fromNow: s === now))
        if let a = s.scroller?.contentView, let b = other.scroller?.contentView, abs(a.bounds.origin.x - b.bounds.origin.x) > 0.5 {
            syncing = true; b.scroll(to: b.constrainBoundsRect(NSRect(origin: NSPoint(x: a.bounds.origin.x, y: b.bounds.origin.y), size: b.bounds.size)).origin)
            other.scroller?.reflectScrolledClipView(b); syncing = false
        }
    }

   // ---------- what is asked ----------

    func act(_ a: DiffAction) {
        switch a {
        case .step(let by): step(by)
        case .arrange: rearrange(); keys()
        case .link: model.linked.toggle(); if model.linked { align(from: now) }
        case .choose: chooseBuild()
        case .previous: reader?.pinBuild(false)
        case .pin: reader?.pinBuild(true)
        case .hide: reader?.hideDiff()
        }
    }
    /// As Slides' page diff moves its pages between its arrangements.
    private func rearrange() {
        let old = [before, now].map { s -> (frame: CGRect, scale: CGFloat, place: DiffPlace?, at: NSPoint?) in
            let p = place(of: s); return (s.frame, s.scaleFactor, p, p.flatMap { point(s, $0) })
        }
        chosenRow = !(row ?? false); layoutNow(settled: true)
        guard showing, moving.isEmpty, !stillMotion else { return }
        var fs: [Flight] = []
        for (k, s) in [before, now].enumerated() {
            let o = old[k]
            guard let p = o.place, let aOld = o.at, let aNew = point(s, p) else { return }
            let ratio = s.scaleFactor / max(0.01, o.scale)
            let start = CGRect(x: aNew.x + (o.frame.minX - aOld.x) * ratio, y: aNew.y + (o.frame.minY - aOld.y) * ratio, width: o.frame.width * ratio, height: o.frame.height * ratio)
            let room = start.union(s.frame)
            guard let pic = picture(of: s, region: room, sharp: max(1, 1 / ratio)) else { return }
            let onOld = CGRect(x: aOld.x + (room.minX - aNew.x) / ratio, y: aOld.y + (room.minY - aNew.y) / ratio, width: room.width / ratio, height: room.height / ratio)
            fs.append(Flight(pic: pic, at: (onOld, room), clip: (o.frame, s.frame), side: k, corners: (Self.panelRadius, Self.panelRadius)))
        }
        hideBadges(); divider(false, animated: false)
        veil(before, true); veil(now, true); showWashes(false)
        fly(fs, forward: true) { [weak self] in
            guard let self else { return }
            self.showWashes(true); self.veil(self.before, false); self.veil(self.now, false); self.divider(true)
        }
    }
    /// The newest build is listed as Now, not to be chosen: without it the list seems to have missed it.
    private func chooseBuild() {
        guard let w = window else { return }
        buildMenu().popUp(positioning: nil, at: convert(w.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil), in: self)
    }
    func buildMenu() -> NSMenu {
        let menu = NSMenu(), builds = reader?.builds ?? [], pinned = reader?.pinned?.time
        func item(_ title: String, _ action: Selector, on: Bool) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: ""); i.target = self; i.state = on ? .on : .off; return i
        }
        menu.addItem(item(String(localized: "Previous Build"), #selector(choosePrevious(_:)), on: pinned == nil))
        menu.addItem(item(String(localized: "Pin This Build"), #selector(choosePin(_:)), on: pinned != nil && pinned == builds.last?.time))
        let older = builds.dropLast().reversed()
        if let p = pinned, !builds.contains(where: { $0.time == p }) { menu.addItem(item(String(localized: "Pinned at \(Reader.when(p))", comment: "A build kept for the diff, by the time it was made"), #selector(chooseNothing(_:)), on: true)) }
        if let newest = builds.last {
            menu.addItem(.separator())
            menu.addItem(NSMenuItem(title: String(localized: "\(Reader.when(newest.time)) · Now", comment: "The newest build in the diff's build menu, by its time"), action: nil, keyEquivalent: ""))   // no action: greyed
            for b in older {
                let i = item(Reader.when(b.time), #selector(chooseKept(_:)), on: pinned == b.time); i.representedObject = b.time
                menu.addItem(i)
            }
        }
        return menu
    }
    @objc private func choosePrevious(_ sender: Any?) { act(.previous) }
    @objc private func choosePin(_ sender: Any?) { act(.pin) }
    @objc private func chooseNothing(_ sender: Any?) {}   // the build pinned, chosen again: it stays
    @objc private func chooseKept(_ sender: NSMenuItem) { if let t = sender.representedObject as? Date { reader?.pinBuild(at: t) } }
    func step(_ by: Int) {
        guard model.count > 0 else { NSSound.beep(); return }
        let to = model.step == 0 ? (by > 0 ? 1 : model.count) : model.step + by
        guard (1...model.count).contains(to) else { NSSound.beep(); return }
        go(to)
    }
    func go(_ n: Int, record: Bool = true) {
        guard result.changes.indices.contains(n - 1) else { return }
        if record, let b = before.scroller?.contentView.bounds.origin, let a = now.scroller?.contentView.bounds.origin { jumps.append((b, a, model.step)); if jumps.count > 100 { jumps.removeFirst() } }
        model.step = n
        let c = result.changes[n - 1]
        setPlace(now, c.nowAt); setPlace(before, c.beforeAt)
        pageMoved(now); pageMoved(before)
    }
    func back() {
        guard let j = jumps.popLast() else { NSSound.beep(); return }
        for (s, o) in [(before, j.before), (now, j.now)] {
            guard let sv = s.scroller else { continue }
            syncing = true; sv.contentView.scroll(to: o); sv.reflectScrolledClipView(sv.contentView); syncing = false
        }
        model.step = j.step
    }
    /// nil: fitted again
    func zoom(_ f: CGFloat?) {
        let keep = place(of: now), keepBefore = place(of: before)
        zoomBy = f.map { min(6, max(0.4, zoomBy * $0)) } ?? 1
        scale()
        if let keep { setPlace(now, keep) }
        centre(now); keepOther(keepBefore)
        zoomShown()
    }
    func keys() { window?.makeFirstResponder(now) }
    func key(_ e: NSEvent, on s: DiffSide) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .control, .option])
        if mods == .control, e.charactersIgnoringModifiers == "o" { pending = nil; back(); return true }
        guard mods.isEmpty, let k = e.charactersIgnoringModifiers, let ch = k.first else { pending = nil; return false }
        if let p = pending {
            pending = nil
            if ch == "c" { step(p == "]" ? 1 : -1); return true }
            if p == "g", ch == "g" { scrollTo(s, end: false); return true }
        }
        let page = s.scroller?.contentView.bounds.height ?? s.bounds.height
        switch ch {
        case "]", "[", "g": pending = ch
        case "G": scrollTo(s, end: true)
        case "j": scroll(s, by: 60)
        case "k": scroll(s, by: -60)
        case "d": scroll(s, by: s.bounds.height / 2, screen: true)
        case "u": scroll(s, by: -s.bounds.height / 2, screen: true)
        case " ": scroll(s, by: (e.modifierFlags.contains(.shift) ? -0.9 : 0.9) * s.bounds.height, screen: true)
        case "h": sideways(s, by: -60)
        case "l": sideways(s, by: 60)
        case "+", "=": zoom(1.25)
        case "-": zoom(1 / 1.25)
        case "0": zoom(nil)
        case "\t": window?.makeFirstResponder(s === now ? before : now)
        case "\u{1b}": reader?.hideDiff()
        default: _ = page; return false
        }
        return true
    }
    /// `dy` in the page's points, or the screen's with `screen`; down for positive
    private func scroll(_ s: DiffSide, by dy: CGFloat, screen: Bool = false) {
        guard let sv = s.scroller, let doc = sv.documentView else { return }
        let clip = sv.contentView, step = screen ? dy / max(0.01, s.scaleFactor) : dy
        var o = clip.bounds.origin
        o.y += doc.isFlipped ? step : -step
        clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: o, size: clip.bounds.size)).origin); sv.reflectScrolledClipView(clip)
    }
    private func sideways(_ s: DiffSide, by dx: CGFloat) {
        guard let sv = s.scroller else { return }
        let clip = sv.contentView
        var o = clip.bounds.origin; o.x += dx
        clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: o, size: clip.bounds.size)).origin); sv.reflectScrolledClipView(clip)
    }
    private func scrollTo(_ s: DiffSide, end: Bool) {
        guard let d = s.document, d.pageCount > 0 else { return }
        setPlace(s, end ? Double(d.pageCount) : 0)
        follow(from: s)
    }

    /// in pages; 0: the same text
    var gap: Double {
        guard let a = place(of: now), let b = place(of: before) else { return -1 }
        return (abs(BuildDiff.map(a, result.links, fromNow: true) - b) * 1000).rounded() / 1000
    }
}

// ---------- the glass: the names on the divider, the bar ----------

struct DiffNames: View {
    @ObservedObject var model: DiffModel
    let side: Int   // 0 Before, 1 Now
    var always = false   // the sizer's
    @Environment(\.cardGlass) private var glass
    var body: some View {
        GlassEffectContainer(spacing: 0) {
            if (model.shown && model.landed) || always { capsule.glassEffectTransition(.materialize) }
        }
        .fixedSize()
        .allowsHitTesting(false)
    }
    /* Slides' page names (PageDiff.name) */
    private var capsule: some View {
        HStack(spacing: 5) {
            if side == 0 || !model.row { arrow }
            if side == 0 { Text("Before", comment: "The diff's side: the earlier build") } else { Text("Now", comment: "The diff's side: the newest build") }
            if side == 1 && model.row { arrow }
        }
        .font(.system(size: 11, weight: .semibold))
        .padding(.horizontal, 8).frame(height: 20)
        .glassEffect(glass ?? .regular, in: .capsule)
        .padding(4)
    }
    private var arrow: some View {
        Image(systemName: model.row ? (side == 0 ? "arrow.left" : "arrow.right") : (side == 0 ? "arrow.up" : "arrow.down"))
            .font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
    }
}

/// No Hide Diff of its own: the column's Diff button, ⌘D and Esc hide it.
struct DiffBar: View {
    @ObservedObject var model: DiffModel
    var always = false   // the sizer's
    @Environment(\.cardGlass) private var glass
    static let type = Font.system(size: 12, weight: .semibold)
    /* Slides' diff bar's sizes */
    static let chrome = Chrome(size: 30, symbol: 13, weight: .semibold)
    var body: some View {
        GlassEffectContainer(spacing: 0) {
            if model.shown || always { row.glassEffectTransition(.materialize) }
        }
        .fixedSize()
    }
    private var row: some View {
            HStack(spacing: 10) {
                /* the order of Slides' diff bar */
                CardButton(symbol: model.row ? "rectangle.split.1x2" : "rectangle.split.2x1", help: model.row ? "Above and Below" : "Side by Side") { model.act(.arrange) }
                /* as Slides' overview button (Deck.swift, viewButtons): the whole glass lit, never a chip inside it */
                CardButton(symbol: "link", help: model.linked ? "Scroll Apart" : "Scroll Together", lit: model.linked) { model.act(.link) }
                HStack(spacing: 0) {
                    CardPart(help: "Previous Change ([c)") { model.act(.step(-1)) } label: { symbol("chevron.left", small: true).frame(width: 26, height: 24) }
                    (model.working ? Text("Comparing…") : model.count == 0 ? Text("No changes") : Text("\(model.step == 0 ? "–" : String(model.step)) of \(model.count)", comment: "The diff: the change shown of all changes"))
                        .monospacedDigit().lineLimit(1).fixedSize().padding(.horizontal, 2)
                    CardPart(help: "Next Change (]c)") { model.act(.step(1)) } label: { symbol("chevron.right", small: true).frame(width: 26, height: 24) }
                }
                .padding(.horizontal, 3).frame(height: 30).glassEffect((glass ?? .regular).interactive(), in: .capsule)
                /* AppKit's menu: a SwiftUI Menu here is drawn under the pages */
                CardButton(title: model.pinned.map { "Pinned at \($0)" } ?? "Previous Build", trailing: "chevron.down", help: "The Build Compared Against") { model.act(.choose) }
            }
            .font(Self.type)
            .environment(\.chrome, Self.chrome)
            .contentTransition(.identity)   /* no fade between words, as Slides' */
            .padding(4)
    }
    private func symbol(_ name: String, small: Bool = false) -> some View {
        Image(systemName: name).font(.system(size: small ? 11 : 13, weight: .semibold)).frame(width: small ? 14 : 22, height: 22)
    }
}

// ---------- the builds kept between launches ----------

/// Application Support/Proof/Builds/<the PDF's path, hashed>/, each build its PDF and its text (yyyyMMdd-HHmmss-SSS.pdf
/// and.txt). Only a build's (SyncTeX data beside it): a paper only read is never copied.
enum BuildStore {
    static let kept = 8
    /// Settings' `keepBuilds`, on unless turned off
    static var keeping: Bool {
        return UserDefaults.standard.object(forKey: "keepBuilds") as? Bool ?? true
    }
    /// Settings' button
    static func trashAll() {
        for f in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.trashItem(at: f, resultingItemURL: nil) }
    }
    static var root: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent(bundleID == "local.proof.reader" ? "Proof" : bundleID).appendingPathComponent("Builds")
    }
    static func folder(for pdf: URL) -> URL {
        var h: UInt64 = 1469598103934665603   // FNV-1a, as the chats' folders are named (ProofChat.swift)
        for b in pdf.standardizedFileURL.path.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return root.appendingPathComponent(String(h, radix: 16))
    }
    private static let stamp: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss-SSS"; f.locale = Locale(identifier: "en_US_POSIX"); return f }()
    /// the oldest first
    static func load(for pdf: URL) -> [(time: Date, data: Data, text: String)] {
        guard keeping else { return [] }
        let dir = folder(for: pdf), fm = FileManager.default
        let names = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".pdf") }.sorted()
        return names.suffix(kept).compactMap { n in
            let base = String(n.dropLast(4))
            guard let t = stamp.date(from: base), let d = try? Data(contentsOf: dir.appendingPathComponent(n)),
                  let text = try? String(contentsOf: dir.appendingPathComponent(base + ".txt"), encoding: .utf8) else { return nil }
            return (t, d, text)
        }
    }
    /// `replacing`: the newest is this build run again
    static func save(_ b: (time: Date, data: Data, text: String), for pdf: URL, replacing: Bool) {
        guard keeping else { return }
        let dir = folder(for: pdf), fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var names = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".pdf") }.sorted()
        if replacing, let last = names.popLast() {
            for x in [last, String(last.dropLast(4)) + ".txt"] { try? fm.removeItem(at: dir.appendingPathComponent(x)) }
        }
        let base = stamp.string(from: b.time)
        try? b.data.write(to: dir.appendingPathComponent(base + ".pdf"))
        try? b.text.write(to: dir.appendingPathComponent(base + ".txt"), atomically: true, encoding: .utf8)
        names.append(base + ".pdf")
        for old in names.dropLast(kept) { for x in [old, String(old.dropLast(4)) + ".txt"] { try? fm.removeItem(at: dir.appendingPathComponent(x)) } }
    }
    static func clean() {
        let fm = FileManager.default, old = Date().addingTimeInterval(-30 * 24 * 3600)
        for f in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            let used = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if used < old { try? fm.trashItem(at: f, resultingItemURL: nil) }
        }
    }
}
