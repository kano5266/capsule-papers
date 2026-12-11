// the card under a link or a mention the pointer rests on, drawn at 85%. It stays while the pointer crosses to it and
// rests on it, and goes at once when the page moves or zooms, or a click or a key comes elsewhere.
import AppKit
import PDFKit
import SwiftUI
import ProofCore

@MainActor final class CiteModel: ObservableObject {
    @Published var on = false
    @Published var image: NSImage?
    @Published var size = CGSize.zero   // in points
    /// The PDF's label for the page shown; nil for a citation's reference.
    @Published var page: String?
    @Published var pageOnTop = false
}

/// Sized to its card and a margin round it for the glass's edge.
final class CitePopup: NSView {
    static let margin: CGFloat = 10
    let model = CiteModel()
    private lazy var host: NSHostingView<ModifiedContent<CiteCard, TintedGlassRoot>> = {
        let h = NSHostingView(rootView: CiteCard(model: model).modifier(TintedGlassRoot()))
        h.sizingOptions = []; h.safeAreaRegions = []
        return h
    }()
    /// waiting: the pointer resting before it shows; going: a moment's grace once the pointer leaves the link and the card.
    weak var link: PDFAnnotation?
    var waiting: DispatchWorkItem?
    private var going: DispatchWorkItem?
    static let grace = 0.4
    var onClick: (() -> Void)?
    var onScroll: ((NSEvent) -> Void)?
    /// The scroll's place when shown; a bounds change that moves nothing does not take it away.
    var shownAt: NSPoint?
    /// What the popup is for, shown or waited on; `jump` a mention's target, once found.
    var ask: CiteWork.Ask?
    var jump: CiteWork.Jump?
    let work = CiteWork()
    let tint = CiteTint()

    init() {
        super.init(frame: .zero)
        host.frame = bounds; host.autoresizingMask = [.width, .height]
        addSubview(host)
    }
    required init?(coder: NSCoder) { fatalError("the popup is made in code") }
    var card: NSRect { frame.insetBy(dx: CitePopup.margin, dy: CitePopup.margin) }
    /// The link or mention it was shown for, in the superview's points.
    var from: NSRect?
    /// Whether a point is on the way from the link to the card: the gap between them, widening from the link's width to
    /// the card's, as a menu keeps its submenu while the pointer crosses to it.
    func onTheWay(_ p: NSPoint) -> Bool {
        guard model.on, let l = from else { return false }
        let c = card
        let (near, far): (CGFloat, CGFloat) = c.maxY <= l.minY + 1 ? (l.minY, c.maxY) : (l.maxY, c.minY)   // under it, or over
        guard near != far, (min(near, far)...max(near, far)).contains(p.y) else { return false }
        let t = (p.y - near) / (far - near)
        return p.x >= l.minX + t * (c.minX - l.minX) - 2 && p.x <= l.maxX + t * (c.maxX - l.maxX) + 2
    }
    override func hitTest(_ p: NSPoint) -> NSView? { model.on && card.contains(p) ? self : nil }
    override func mouseDown(with e: NSEvent) { onClick?() }
    override func scrollWheel(with e: NSEvent) { onScroll?(e) }
    override func resetCursorRects() { if model.on { addCursorRect(bounds.insetBy(dx: CitePopup.margin, dy: CitePopup.margin), cursor: .pointingHand) } }

    func stay() { going?.cancel(); going = nil }
    func leave() {
        guard model.on else { hide(); return }
        guard going == nil else { return }
        let w = DispatchWorkItem { [weak self] in self?.hide() }
        going = w
        DispatchQueue.main.asyncAfter(deadline: .now() + CitePopup.grace, execute: w)
    }

    func forget(reading data: Data? = nil) { work.forget(reading: data) }

    func show(_ image: NSImage, size: CGSize, page: String? = nil, pageOnTop: Bool = false) {
        var t = Transaction(animation: model.on ? nil : MarkBar.motion(true)); t.disablesAnimations = model.on
        withTransaction(t) { model.image = image; model.size = size; model.page = page; model.pageOnTop = pageOnTop; model.on = true }
        stay(); window?.invalidateCursorRects(for: self)
    }
    /// Away if the page has moved since it was shown (the scroll's place, in the scroll's points).
    func pageMoved(to now: NSPoint?) {
        // the card once shown, or the tint before it, which a zoom under a resting pointer would leave where the words were
        guard let was = model.on ? shownAt : (tint.isHidden ? nil : tintAt), let now,
              abs(now.x - was.x) > 0.5 || abs(now.y - was.y) > 0.5 else { return }
        hide()
    }
    /// The scroll's place when the tint was laid, as `shownAt` is the card's.
    var tintAt: NSPoint?
    func hide() {
        waiting?.cancel(); waiting = nil; link = nil; ask = nil; jump = nil; stay(); tint.clear()
        guard model.on else { return }
        withTransaction(Transaction(animation: MarkBar.motion(false))) { model.on = false }
        window?.invalidateCursorRects(for: self)
    }
}

/// What the pointer is on, once it finds something, until its card goes.
final class CiteTint: NSView {
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true }
    required init?(coder: NSCoder) { fatalError("made in code") }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    private(set) var boxes: [NSRect] = []
    /// The boxes, in the superview's points; on the night's tone when the page is turned dark.
    func show(_ rects: [NSRect], night: Bool) {
        boxes = rects.map { $0.insetBy(dx: -2, dy: -1) }
        guard let first = boxes.first else { clear(); return }
        let all = boxes.dropFirst().reduce(first) { $0.union($1) }
        frame = all
        let colour = AppColour.chosen().rows(night: night).cgColor
        layer?.sublayers = boxes.map { b in
            let l = CALayer(); l.frame = b.offsetBy(dx: -all.minX, dy: -all.minY); l.backgroundColor = colour; l.cornerRadius = 3; return l
        }
        isHidden = false
    }
    func clear() { boxes = []; layer?.sublayers = nil; isHidden = true }
    func contains(_ p: NSPoint) -> Bool { boxes.contains { $0.contains(p) } }
}

struct CiteCard: View {
    @ObservedObject var model: CiteModel
    var body: some View {
        FloatingCard(shown: model.on && model.image != nil, caption: model.page.map { Text("Page \($0)") }, captionOnTop: model.pageOnTop) {
            if let image = model.image {
                Image(nsImage: image).resizable().interpolation(.high)
                    .frame(width: model.size.width, height: model.size.height)
                    .clipShape(FloatingCard<EmptyView>.inner)
            }
        }
    }
}

extension Reader {
    /// `p` nil: the pointer gone from the page, or a click, a key, a scroll.
    func pointer(at p: NSPoint?) {
        guard let p, pdf.tool == nil else { cite.hide(); return }
        // on the way to the card: it stays, and nothing crossed is asked for
        if cite.onTheWay(view.convert(p, from: pdf)) { cite.stay(); return }
        // on the card (PDFKit's tracking tells the moves over it too): it stays, the pointer a hand
        if cite.model.on, cite.card.contains(view.convert(p, from: pdf)) { cite.stay(); NSCursor.pointingHand.set(); return }
        guard let page = pdf.page(for: p, nearest: false), let doc = pdf.document else { cite.leave(); return }
        let at = pdf.convert(p, to: page), index = doc.index(for: page)
        // a mention standing on the PDF's own link is that link, its tint the whole mention ("Figure 1" for a linked "1")
        let ask: CiteWork.Ask, link: PDFAnnotation?, lines: [CGRect], hand: Bool
        func span(_ m: LinkFinder.Mention) -> [CGRect] { m.lines.isEmpty ? [m.rect] : m.lines }
        if let a = page.annotation(at: at), a.type == "Link", LinkFinder.target(of: a) != nil {
            let around = LinkFinder.mention(around: a, on: page)
            link = around?.link ?? a; ask = .link(page: index, bounds: link!.bounds); lines = around.map { LinkFinder.span(of: $0.mention, on: page) } ?? [a.bounds]; hand = false
        } else if let m = LinkFinder.mention(at: at, on: page) {
            if let a = LinkFinder.link(for: m, on: page) { ask = .link(page: index, bounds: a.bounds); link = a; lines = LinkFinder.span(of: m, on: page) }
            else { ask = .mention(page: index, m); link = nil; lines = span(m) }
            hand = true
        } else { cite.leave(); return }
        if cite.ask == ask {
            cite.stay()
            if hand, !cite.tint.isHidden { NSCursor.pointingHand.set() }
            return
        }
        cite.hide()
        cite.ask = ask; cite.link = link
        // the tint, and a mention's hand, only once it finds something, as Zotero counts a citation only when it
        // resolves ("In 2005" finds nothing)
        cite.work.check(ask, in: doc) { [weak self] jump in
            guard let self, let jump, self.cite.ask == ask, self.pdf.document === doc else { return }
            if link == nil { self.cite.jump = jump.page < 0 ? nil : jump }
            if hand { NSCursor.pointingHand.set() }
            self.cite.tint.show(lines.map { self.view.convert(self.pdf.convert($0, from: page), from: self.pdf) }, night: self.inverted)
            self.cite.tintAt = self.pdf.scroller?.contentView.bounds.origin
        }
        let wait = DispatchWorkItem { [weak self] in guard let self, self.cite.ask == ask else { return }; self.showCite(ask) }
        cite.waiting = wait
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: wait)
    }

    /// The mentions with no link on the pages shown, for Click with keyboard beside the PDF's own links
    /// (Reader.linkTargets).
    func mentionTargets() -> [Hints.Target] {
        guard let w = pdf.window, let doc = pdf.document else { return [] }
        var out: [Hints.Target] = []
        for page in pdf.visiblePages {
            let i = doc.index(for: page)
            for m in signs.mentions(on: page) {
                let r = pdf.convert(m.lines.first ?? m.rect, from: page)
                guard r.width > 1, r.height > 1, pdf.visibleRect.intersects(r) else { continue }
                out.append(Hints.Target(frame: w.convertToScreen(pdf.convert(r, to: nil)), kind: .link, name: "mention \(m.label)") { [weak self] _ in
                    guard let self else { return }
                    self.cite.hide()
                    self.cite.work.check(.mention(page: i, m), in: doc) { [weak self] jump in
                        guard let self, let jump, jump.page >= 0, self.pdf.document === doc, let to = doc.page(at: jump.page) else { return }
                        self.pdf.followLink(to: PDFDestination(page: to, at: jump.point))
                    }
                })
            }
        }
        return out
    }

    /// On a mention's word beside its link ("Figure" of a linked "1"), the link followed; on the link itself, PDFKit's.
    func pressed(at p: NSPoint) -> Bool {
        guard cite.link != nil || cite.jump != nil, cite.tint.contains(view.convert(p, from: pdf)) else { return false }
        if cite.link != nil, let page = pdf.page(for: p, nearest: false), let a = page.annotation(at: pdf.convert(p, to: page)), a.type == "Link" { return false }
        followCite()
        return true
    }
    func pointerLeft() { cite.leave() }
    /// Through PDFKit's go(to:), so Ctrl-o comes back.
    func followCite() {
        let link = cite.link, jump = cite.jump
        cite.hide()
        if let link { pdf.follow(link) }
        else if let jump, let page = pdf.document?.page(at: jump.page) { pdf.followLink(to: PDFDestination(page: page, at: jump.point)) }
    }

    func showCite(_ a: PDFAnnotation, on page: PDFPage) {
        guard let doc = pdf.document else { return }
        cite.hide()
        let ask = CiteWork.Ask.link(page: doc.index(for: page), bounds: a.bounds)
        cite.ask = ask; cite.link = a
        showCite(ask)
    }
    func showCite(_ ask: CiteWork.Ask) {
        cite.waiting = nil
        guard let doc = pdf.document, let window = view.window else { return }
        let fit = CiteWork.Fit(scale: pdf.scaleFactor, room: view.bounds.width - leftInset - 2 * (8 + CitePopup.margin + Frame.floatingInset),
                               height: view.bounds.height, backing: window.backingScaleFactor, inverted: inverted)
        cite.work.answer(ask, in: doc, fit: fit) { [weak self] drawn in
            guard let self, self.cite.ask == ask, let drawn, let page = doc.page(at: ask.page), self.pdf.document === doc else { return }
            let size = drawn.size
            let card = CGSize(width: size.width + 2 * Frame.floatingInset, height: size.height + 2 * Frame.floatingInset)
            let link = self.view.convert(self.pdf.convert(ask.rect, from: page), from: self.pdf)
            // the page's capsule on the side away from the link: under the card shown under it, over the card shown over it
            let extra = drawn.page == nil ? 0 : Frame.captionHeight + Frame.captionGap
            var y = link.minY - 6 - card.height - extra, over = false
            if y < 8 { y = min(link.maxY + 6, self.view.bounds.height - self.barInset - card.height - extra - 4); over = true }
            let x = min(max(self.leftInset + 8, link.midX - card.width / 2), self.view.bounds.width - 8 - card.width)
            self.cite.frame = NSRect(x: x - CitePopup.margin, y: y - CitePopup.margin, width: card.width + 2 * CitePopup.margin, height: card.height + extra + 2 * CitePopup.margin)
            self.cite.jump = drawn.jump
            self.cite.shownAt = self.pdf.scroller?.contentView.bounds.origin
            self.cite.from = link
            self.cite.show(drawn.image, size: size, page: drawn.page, pageOnTop: over)
        }
    }
}

/// The card's finding and drawing, on a queue of its own, as Skim draws its previews off the main thread and Zotero in
/// a worker: on a second, read-only PDFDocument of the same file, as PDFKit's document is not to be shared across
/// threads. A document with no file is read where it is, on main.
final class CiteWork {
    typealias Ask = CiteSearch.Ask
    typealias Jump = CiteSearch.Jump
    /// The view's measures when asked: the page's scale, the room across, the view's height, the screen's pixels.
    struct Fit { let scale, room, height, backing: CGFloat; let inverted: Bool }
    struct Drawn { let image: NSImage; let size: CGSize; let text: String; let jump: Jump?; let page: String? }

    static let shrink: CGFloat = 0.85   // the card's type to the page's
    private let queue = DispatchQueue(label: "proof.cite", qos: .userInitiated)
    private var copy: CiteSearch?   // the queue's alone
    private var reading: Data?   // the queue's alone: the bytes its next copy is made from
    private var here: CiteSearch?   // main's, for a document with no file
    private let lock = NSLock()   // the asks waiting
    private var cards: [() -> Void] = [], pages: [() -> Void] = [], running = false

    /// The card for what is asked, handed back on main (nil: nothing found).
    func answer(_ ask: Ask, in doc: PDFDocument, fit: Fit, then: @escaping (Drawn?) -> Void) {
        run(doc, { $0.drawn(ask, fit: fit) }, then)
    }
    /// Whether what is asked finds anything, handed back on main: nil for nothing, else a mention's target (a page of
    /// -1 for a link, which goes where it goes); what is found is kept, for the card that follows.
    func check(_ ask: Ask, in doc: PDFDocument, then: @escaping (Jump?) -> Void) {
        run(doc, { f in f.find(ask).map { $0.jump ?? Jump(page: -1, point: .zero) } }, then)
    }
    private func run<T>(_ doc: PDFDocument, _ work: @escaping (CiteSearch) -> T?, _ then: @escaping (T?) -> Void) {
        guard let url = doc.documentURL else {
            if here?.doc !== doc { here = CiteSearch(doc) }
            then(work(here!)); return
        }
        enqueue(card: true) { [weak self] in
            let d = self?.search(url).flatMap(work)
            DispatchQueue.main.async { then(d) }
        }
    }
    /// For the marks and Click with keyboard's labels; a document with no file has none.
    func marks(onPage i: Int, in doc: PDFDocument, then: @escaping (_ mentions: [LinkFinder.Mention], _ links: [[CGRect]]) -> Void) {
        guard let url = doc.documentURL else { then([], []); return }
        enqueue(card: false) { [weak self] in
            let found = self?.search(url)?.marks(onPage: i)
            DispatchQueue.main.async { then(found?.mentions ?? [], found?.links ?? []) }
        }
    }
    /// The page's turn that sets its text upright (Sideways.swift), handed back on main; nil for a page read as it is.
    func upright(onPage i: Int, in doc: PDFDocument, then: @escaping (Int?) -> Void) {
        guard let url = doc.documentURL else { then(doc.page(at: i).flatMap(Sideways.upright)); return }
        enqueue(card: false) { [weak self] in
            let up = self?.search(url)?.upright(onPage: i)
            DispatchQueue.main.async { then(up) }
        }
    }
    /// Every page's text joined, read on the copy, which reads the same text for the marks; handed back on main.
    func text(of doc: PDFDocument, then: @escaping (String) -> Void) {
        guard let url = doc.documentURL else { then(CiteSearch.text(of: doc)); return }
        enqueue(card: false) { [weak self] in
            let text = self?.search(url).map { CiteSearch.text(of: $0.doc) } ?? ""
            DispatchQueue.main.async { then(text) }
        }
    }
    /// The file was read again: ahead of the pages' marks waiting, which read it afresh. `data`: the bytes the window
    /// read, for the copy to be that build and not one LaTeX writes after it.
    func forget(reading data: Data? = nil) { here = nil; enqueue(card: true) { [weak self] in self?.copy = nil; self?.reading = data } }
    /// Where what was found is kept, a file a PDF (CiteSearch.Saved): the app's caches, which the system may empty.
    static let saving: URL? = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent(Bundle.main.bundleIdentifier ?? "Proof").appendingPathComponent("Citations")

    private func search(_ url: URL) -> CiteSearch? {
        if copy?.url != url {
            copy?.save()
            let doc = reading.flatMap(PDFDocument.init(data:)) ?? PDFDocument(url: url); reading = nil
            copy = doc.map { CiteSearch($0, url: url, saving: CiteWork.saving) }
        }
        return copy
    }
    private func enqueue(card: Bool, _ job: @escaping () -> Void) {
        lock.lock()
        if card { cards.append(job) } else { pages.append(job) }
        let start = !running
        running = true
        lock.unlock()
        if start { queue.async { [weak self] in self?.drain() } }
    }
    /// The asks run one at a time, every card waiting before any page's marks.
    private func drain() {
        while true {
            lock.lock()
            let job = !cards.isEmpty ? cards.removeFirst() : !pages.isEmpty ? pages.removeFirst() : nil
            if job == nil { running = false }
            lock.unlock()
            guard let job else { copy?.save(); return }   // nothing waiting: what was found kept for the next opening
            job()
        }
    }
}

extension CiteSearch {
    /// The card's picture: a little smaller than the page, an aside to it, but not under the PDF's printed size unless
    /// the page itself is shown smaller; smaller still only where it would not fit the window.
    func drawn(_ ask: Ask, fit: CiteWork.Fit) -> CiteWork.Drawn? {
        guard let (e, jump, page) = find(ask) else { return nil }
        let wide = e.pieces.map(\.rect.width).max() ?? 0, white: CGFloat = 4   // page points of paper above and below the lines
        let tall = e.pieces.reduce(2 * white) { $0 + $1.rect.height }
        let k = min(max(fit.scale * CiteWork.shrink, min(fit.scale, 1)), fit.room / max(wide, 1), fit.height * 0.6 / max(tall, 1))
        guard let image = Self.draw(e, scale: k * fit.backing, white: white, inverted: fit.inverted) else { return nil }
        return CiteWork.Drawn(image: image, size: CGSize(width: wide * k, height: tall * k), text: e.text, jump: jump, page: page)
    }

    /// One Core Image context for every citation turned dark: a context is costly to make.
    private static let inverting = CIContext()
    /// The entry's pieces drawn one under the other on white, at `scale` pixels a page point; turned dark with the page
    /// when it is (Reader.toggleInvert's filters, the popup lying outside the page's view).
    static func draw(_ e: CiteFinder.Entry, scale s: CGFloat, white: CGFloat, inverted: Bool) -> NSImage? {
        let w = (e.pieces.map(\.rect.width).max() ?? 0), h = e.pieces.reduce(2 * white) { $0 + $1.rect.height }
        guard w > 0, let ctx = CGContext(data: nil, width: Int((w * s).rounded(.up)), height: Int((h * s).rounded(.up)), bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(.white); ctx.fill(CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
        ctx.scaleBy(x: s, y: s)
        var top = h - white
        for p in e.pieces {
            ctx.saveGState()
            ctx.translateBy(x: 0, y: top - p.rect.height)
            ctx.clip(to: CGRect(x: 0, y: 0, width: p.rect.width, height: p.rect.height))
            ctx.translateBy(x: -p.rect.minX, y: -p.rect.minY)
            p.page.draw(with: .mediaBox, to: ctx)
            // the window's target, dotted (a link to no kind of thing: where it lands)
            if let m = e.mark, p.page === e.pieces.first?.page, p.rect.contains(m) {
                ctx.setFillColor(CGColor(red: 0.96, green: 0.48, blue: 0.48, alpha: 0.9))
                ctx.fillEllipse(in: CGRect(x: m.x - 3, y: m.y - 3, width: 6, height: 6))
            }
            ctx.restoreGState()
            top -= p.rect.height
        }
        guard var cg = ctx.makeImage() else { return nil }
        if inverted, let inv = CIFilter(name: "CIColorInvert"), let hue = CIFilter(name: "CIHueAdjust") {
            inv.setValue(CIImage(cgImage: cg), forKey: kCIInputImageKey)
            hue.setValue(inv.outputImage, forKey: kCIInputImageKey); hue.setValue(Double.pi, forKey: kCIInputAngleKey)
            if let out = hue.outputImage, let made = Self.inverting.createCGImage(out, from: out.extent) { cg = made }
        }
        return NSImage(cgImage: cg, size: NSSize(width: w * s, height: h * s))
    }
}
