// macOS 27's PDFKit, put right with public calls alone. Each PDF view is watched: KVO on CALayer's sublayers, from the
// document view's layer down through every layer filling a page, tells of what PDFKit adds to a page as it adds it,
// before its first drawing. 26.6 does neither of the two. Its scale: a note, free text, an ink drawing, a shape and a
// link box are each drawn in a layer of its own left at contentsScale 1, one pixel a page point, magnified on screen (a
// highlight's and an underline's layers are of no size, drawn sharp). The layer whose frame lies on an annotation's
// bounds is given the zoom times the screen's scale as it comes and on each zoom (ANNOTATIONS=1 shows the scale each
// layer has and needs). When Apple mends it the scale is already right and nothing is set. Its bubble: once the file is
// read, a highlight or an underline with a note gets a bubble at its top right, as Preview shows it, over Proof's own
// sign (developer.apple.com/forums/thread/848122 knows no switch for it). It is an image view laid in the page's view,
// 2 points past the mark's top right corner (ANNOTATIONS=badge), and is hidden at the end of the turn that added it,
// before Core Animation's commit (ANNOTATIONS=open: never left shown after a commit): a page read again adds it with no
// KVO on its layer's sublayers or its view's subviews.
import AppKit
import PDFKit
import ObjectiveC

@MainActor final class AnnotationWatch: NSObject {
    private static let most: CGFloat = 8 * 1024 * 1024   // pixels a layer: an area round a whole page at the largest zoom would want gigabytes
    nonisolated(unsafe) private static var key: UInt8 = 0

    /// Once a PDF view; again changes nothing.
    static func watch(_ pdf: PDFView) {
        guard #available(macOS 27, *), objc_getAssociatedObject(pdf, &key) == nil else { return }
        let w = AnnotationWatch(pdf)
        objc_setAssociatedObject(pdf, &key, w, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        _ = beforeCommit
        watchers.append { [weak w] in w }
    }

    private final class Watched { weak var layer: CALayer?; let kvo: NSKeyValueObservation
        init(_ l: CALayer, _ k: NSKeyValueObservation) { layer = l; kvo = k } }
    private weak var pdf: PDFView?
    private var watched: [ObjectIdentifier: Watched] = [:]

    private init(_ pdf: PDFView) {
        self.pdf = pdf
        super.init()
        let c = NotificationCenter.default
        c.addObserver(self, selector: #selector(documentChanged), name: .PDFViewDocumentChanged, object: pdf)
        c.addObserver(self, selector: #selector(scaleChanged), name: .PDFViewScaleChanged, object: pdf)
        c.addObserver(self, selector: #selector(documentChanged), name: .PDFViewVisiblePagesChanged, object: pdf)
        documentChanged()
    }

    /// Also as pages come into view: the document view's layer is made once the view is in a window, and a layer laid
    /// out after it was first seen is found here
    @objc private func documentChanged() {
        guard let l = pdf?.documentView?.layer else { return }
        watched = watched.filter { $0.value.layer != nil }   // pages scrolled away are let go by PDFKit
        follow(l)
    }
    @objc private func scaleChanged() {
        documentChanged()
        for w in watched.values { if let l = w.layer { give(in: l) } }
    }

    /// The document view's layer is watched, and under it each layer of its parent's size: a page's layer and the
    /// layers filling it, among them the one PDFKit adds annotation layers to (on 27.2.1 a page's layer, then two plain
    /// layers, then annotations); never a tile or an annotation's layer
    private func follow(_ l: CALayer) {
        let id = ObjectIdentifier(l)
        if watched[id]?.layer !== l {
            let kvo = l.observe(\.sublayers, options: []) { [weak self] layer, _ in
                if Thread.isMainThread { MainActor.assumeIsolated { self?.added(to: layer) } }
                else { DispatchQueue.main.async { self?.added(to: layer) } }
            }
            watched[id] = Watched(l, kvo)
        }
        for s in l.sublayers ?? [] where fills(s) { follow(s) }
        give(in: l)
    }
    /// A layer not laid out yet (of no size) is watched too: it may be the one annotations are added to once it is
    private func fills(_ l: CALayer) -> Bool {
        guard let up = l.superlayer else { return false }
        return up === pdf?.documentView?.layer || l.bounds.isEmpty
            || abs(l.bounds.width - up.bounds.width) < 0.5 && abs(l.bounds.height - up.bounds.height) < 0.5
    }

    private func added(to l: CALayer) {
        follow(l)
    }

    /// Bubbles are looked for once a turn of the main run loop, just before Core Animation commits what the turn
    /// changed (its observer's order is 2000000): AppKit adds a view to a page's with no KVO on the view's subviews or
    /// its layer's sublayers, as when a page read again lays one. A page's views are its overlay and its bubbles, a
    /// few.
    nonisolated(unsafe) private static var watchers: [() -> AnnotationWatch?] = []
    private static let beforeCommit: Void = {
        let o = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 1_999_000) { _, _ in
            MainActor.assumeIsolated {
                watchers = watchers.filter { $0() != nil }
                for w in watchers { w()?.hideBubbles() }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), o, .commonModes)
    }()
    private func hideBubbles() {
        guard let doc = pdf?.documentView else { return }
        for page in doc.subviews { hideBubbles(in: page) }
    }
    private func hideBubbles(in page: NSView) {
        guard let pdf else { return }
        for case let image as NSImageView in page.subviews where !image.isHidden {
            let r = image.convert(image.bounds, to: pdf)
            guard r.width <= 32, r.height <= 32, let on = pdf.page(for: NSPoint(x: r.midX, y: r.midY), nearest: true) else { continue }
            let at = pdf.convert(r, to: on)
            if on.annotations.contains(where: { a in !(a.contents ?? "").isEmpty && abs(at.minX - a.bounds.maxX) <= 8 && abs(at.minY - a.bounds.maxY) <= 8 }) {
                image.isHidden = true
            }
        }
    }

    /// Each sublayer of l, a layer filling a page, drawn at less than the scale wanted and whose frame lies on one of
    /// the page's annotations' bounds within 4 page points
    private func give(in l: CALayer) {
        guard let pdf, let top = pdf.layer, let doc = pdf.document, l !== pdf.documentView?.layer, let kids = l.sublayers else { return }
        let want = pdf.scaleFactor * (pdf.window?.backingScaleFactor ?? 2)
        let low = kids.filter { $0.bounds.width > 0 && $0.bounds.height > 0 && $0.contentsScale < want - 0.01 }
        guard !low.isEmpty else { return }
        let whole = pdf.convertFromLayer(l.convert(l.bounds, to: top))
        guard let page = pdf.page(for: NSPoint(x: whole.midX, y: whole.midY), nearest: true), doc.index(for: page) >= 0 else { return }
        let marks = page.annotations.map { pdf.convert($0.bounds, from: page) }
        guard !marks.isEmpty else { return }
        let near = 4 * pdf.scaleFactor
        for s in low {
            let r = pdf.convertFromLayer(s.convert(s.bounds, to: top))
            guard marks.contains(where: { b in abs(r.midX - b.midX) <= near && abs(r.midY - b.midY) <= near
                && abs(r.width - b.width) <= 2 * near && abs(r.height - b.height) <= 2 * near }) else { continue }
            let wanted = max(1, min(want, (Self.most / (s.bounds.width * s.bounds.height)).squareRoot()))
            if abs(s.contentsScale - wanted) > 0.01 { s.contentsScale = wanted; s.setNeedsDisplay() }
        }
    }
}
