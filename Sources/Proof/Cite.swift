// the card under a link or a mention the pointer rests on, drawn at 85%; on a reference in the list that the text
// cites, a card for each citation. It stays while the pointer crosses to it and rests on it, and goes at once when the
// page moves or zooms, or a click or a key comes elsewhere.
import AppKit
import PDFKit
import SwiftUI
import ProofCore
import CommonPDF

@MainActor final class CiteModel: ObservableObject {
    @Published var on = false
    @Published var image: NSImage?
    @Published var size = CGSize.zero   // in points
    /// Boxes on the picture lit with the tint, in its points from its top left.
    @Published var marks: [CGRect] = []
    /// The PDF's label for the page shown; nil for a citation's reference.
    @Published var page: String?
    @Published var pageOnTop = false
    /// A reference's citations, a card each, or the references of a citation's range (`references`); empty for any
    /// other card.
    @Published var rows: [CiteWork.CitedRow] = []
    /// The rows are a range's references: no count over them, no page beside each.
    @Published var references = false
    @Published var count = 0
    @Published var night = false
    /// The cards' column as tall as the room under or over the reference; past it they scroll.
    @Published var column: CGFloat = 0
    /// One more for each reference shown, so that a column starts at its top.
    @Published var serial = 0
    var tap: ((Int) -> Void)?
    /// Papers' library for the reference shown: its button, drawn while the pointer is on the card.
    @Published var library: LibraryButton?
    /// A range's references: each row's button, by its place.
    @Published var rowLibrary: [Int: LibraryButton] = [:]
    @Published var onCard = false
    /// A first page's author with other papers in the library: their card.
    @Published var person: AuthorCard?
    /// A reference's card keeps a caption row for the button, as a card with a page's capsule has one.
    @Published var buttonRow = false
    var pressed: (LibraryButton) -> Void = { _ in }
    var pressedRow: (Int, LibraryButton) -> Void = { _, _ in }
    var openPaper: (String) -> Void = { _ in }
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
    /// A click on one of a reference's citations, by its place in the column.
    var onRow: ((Int) -> Void)?
    static let rowGap: CGFloat = 6
    var onScroll: ((NSEvent) -> Void)?
    /// The scroll's place when shown; a bounds change that moves nothing does not take it away.
    var shownAt: NSPoint?
    /// What the popup is for, shown or waited on; `jump` a mention's target, once found.
    var ask: CiteWork.Ask?
    var jump: CiteWork.Jump?
    /// The cited reference shown or waited on, by its place in `cited`.
    var reference: Int?
    /// The first page's author shown or waited on, by their place in the library's list (ReaderLibrary.authors).
    var author: Int?
    /// The reference's text whose card is shown, for the library's button.
    var referenceText: String?
    func pointerOnCard(_ on: Bool) { if model.onCard != on { withTransaction(Transaction(animation: MarkBar.motion(on))) { model.onCard = on } } }
    /// The references the text cites and where their entries stand, once every page is read; for `citedFor` alone.
    var cited: [CiteWork.CitedRef]?
    weak var citedFor: PDFDocument?
    var citedAsking = false
    let work = CiteWork()
    let tint = CiteTint()

    init() {
        super.init(frame: .zero)
        host.frame = bounds; host.autoresizingMask = [.width, .height]
        addSubview(host)
        model.tap = { [weak self] i in self?.onRow?(i) }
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
    /// A reference's citations take the clicks and the scrolling themselves (CitedCards); any other card is one click.
    override func hitTest(_ p: NSPoint) -> NSView? {
        guard model.on, card.contains(p) else { return nil }
        // the button's row, under the card or over it, its clicks the button's
        let c = card, row = NSRect(x: c.minX, y: model.pageOnTop ? c.maxY - Frame.captionHeight : c.minY, width: c.width, height: Frame.captionHeight)
        if model.person != nil || model.library != nil && model.onCard && model.rows.isEmpty && row.contains(p) { return super.hitTest(p) }
        return model.rows.isEmpty ? self : super.hitTest(p)
    }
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

    func forget(reading data: Data? = nil) { work.forget(reading: data); cited = nil; citedFor = nil; citedAsking = false }

    func show(_ image: NSImage, size: CGSize, marks: [CGRect] = [], page: String? = nil, pageOnTop: Bool = false) {
        model.person = nil; model.library = nil; model.onCard = false
        var t = Transaction(animation: model.on ? nil : MarkBar.motion(true)); t.disablesAnimations = model.on
        withTransaction(t) { model.rows = []; model.image = image; model.size = size; model.marks = marks; model.page = page; model.pageOnTop = pageOnTop; model.on = true }
        stay(); window?.invalidateCursorRects(for: self)
    }
    func show(_ d: CiteWork.CitedDrawn, column: CGFloat, night: Bool, references: Bool = false) {
        model.person = nil; model.library = nil; model.rowLibrary = [:]; model.onCard = false
        var t = Transaction(animation: model.on ? nil : MarkBar.motion(true)); t.disablesAnimations = model.on
        withTransaction(t) {
            model.image = nil; model.page = nil; model.rows = d.rows; model.references = references; model.count = d.count; model.column = column
            model.night = night; model.serial += 1; model.on = true
        }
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
        waiting?.cancel(); waiting = nil; link = nil; ask = nil; jump = nil; reference = nil; stay(); tint.clear()
        author = nil; referenceText = nil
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
    @Environment(\.appColour) private var colour
    var body: some View {
        ZStack {
            LibraryCiteCard(model: model) {
                MarkedPicture(image: model.image, size: model.size, marks: model.marks, tint: Color(nsColor: colour.rows(night: model.night)))
            }
            AuthorCards(model: model)
            CitedCards(model: model)
        }
    }
}

/// A reference's citations: the count, then a floating card for each, aligned left, its page a caption at its right,
/// all materializing at once; a range's references the same, with no count and no page. Past the room they scroll, the
/// count with them, and pile at the column's edges as Notification Center piles its alerts: a card going out is held at
/// the edge but for 30 % of the scroll, under the card after it at the top and the card before it at the bottom,
/// shrinking toward the edge and fading by the share of it past the edge; nothing is clipped.
struct CitedCards: View {
    @ObservedObject var model: CiteModel
    @Environment(\.appColour) private var colour
    var body: some View {
        // a glass container for each item, not one round them all: one round them all draws their glass in a layer of
        // its own, which the pile's offset, scale and fade never reach
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: CitePopup.rowGap) {
                if !model.references {
                    ZStack(alignment: .topLeading) {
                        count.hidden()
                        HStack(spacing: Frame.captionGap) {
                            GlassGroup(spacing: 0) { if model.on, !model.rows.isEmpty { count } }
                            if model.on, !model.rows.isEmpty { LibraryCaptionButton(model: model, always: true) }
                        }
                    }
                    .modifier(CitedPile())
                }
                ForEach(model.rows.indices, id: \.self) { i in
                    ZStack(alignment: .topLeading) {
                        row(i, picture: false).hidden()
                        HStack(alignment: .top, spacing: Frame.captionGap) {
                            GlassGroup(spacing: 0) { if model.on { row(i, picture: true) } }
                            if model.references, model.on { LibraryCaptionButton(model: model, always: true, row: i) }
                        }
                    }
                    .modifier(CitedPile())
                    .modifier(PileOrder(index: i + 1))
                }
            }
        }
        .id(model.serial)
        .scrollIndicators(.never)
        .scrollClipDisabled()
        .frame(height: model.rows.isEmpty ? 0 : model.column, alignment: .top)
        .padding(CitePopup.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(model.on)
        .ignoresSafeArea()
    }

    private var count: some View {
        FloatingCaption(text: model.count == 1 ? Text("Cited once") : Text("Cited \(model.count) times"))
    }

    private func row(_ i: Int, picture: Bool) -> some View {
        let r = model.rows[i]
        return FloatingCardBody(caption: model.references ? nil : Text("Page \(r.label)"), captionPlace: .trailing, tap: { model.tap?(i) }) {
            MarkedPicture(image: picture ? r.image : nil, size: r.size, marks: r.tints, tint: Color(nsColor: colour.rows(night: model.night)))
        }
    }
}

/// An item of the column going out at an edge: held there but for 30 % of the scroll, shrinking toward the edge by up
/// to 8 % and fading by the share of it past the edge, so it lies under the cards still in the column.
struct CitedPile: ViewModifier {
    func body(content: Content) -> some View {
        content.visualEffect { c, proxy in
            let f = proxy.frame(in: .scrollView(axis: .vertical)), h = max(proxy.size.height, 1)
            let room = proxy.bounds(of: .scrollView(axis: .vertical))?.height ?? .infinity
            let over = f.minY < 0 ? -f.minY : f.maxY > room ? room - f.maxY : 0   // past the top: positive; the bottom: negative
            let under = min(1, abs(over) / h)
            return c.offset(y: over * 0.7).scaleEffect(1 - 0.08 * under, anchor: over > 0 ? .top : .bottom).opacity(1 - under)
        }
    }
}

/// A pile lies under the cards on either edge: in the column's upper half an item is drawn over those before it, in the
/// lower half under them.
struct PileOrder: ViewModifier {
    let index: Int
    @State private var lower = false
    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: Bool.self) { p in
                p.frame(in: .scrollView(axis: .vertical)).midY > (p.bounds(of: .scrollView(axis: .vertical))?.height ?? 0) / 2
            } action: { lower = $0 }
            .zIndex(lower ? Double(-index) : Double(index))
    }
}

extension Reader {
    /// `p` nil: the pointer gone from the page, or a click, a key, a scroll.
    func pointer(at p: NSPoint?) {
        guard let p, pdf.tool == nil else { cite.hide(); return }
        // on the way to the card: it stays, and nothing crossed is asked for
        if cite.onTheWay(view.convert(p, from: pdf)) { cite.stay(); return }
        // on the card (PDFKit's tracking tells the moves over it too): it stays, the pointer a hand
        if cite.model.on, cite.card.contains(view.convert(p, from: pdf)) { cite.stay(); cite.pointerOnCard(true); NSCursor.pointingHand.set(); return }
        cite.pointerOnCard(false)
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
        } else {
            if onAuthor(at, on: page, index: index) { return }
            if !onReference(at, on: page, index: index, in: doc) { cite.leave() }
            return
        }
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

    /// On a reference in the list that the text cites: its entry tinted at once, its citations' cards after the wait a
    /// citation's card waits. The text's citations are read the first time the pointer comes here, behind the cards.
    private func onReference(_ at: CGPoint, on page: PDFPage, index i: Int, in doc: PDFDocument) -> Bool {
        guard let refs = cite.cited, cite.citedFor === doc else {
            if !cite.citedAsking || cite.citedFor !== doc {
                cite.citedAsking = true; cite.citedFor = doc
                cite.work.cited(in: doc) { [weak self] refs in
                    guard let self, self.cite.citedFor === doc else { return }
                    self.cite.cited = refs; self.cite.citedAsking = refs != nil
                }
            }
            return false
        }
        guard let k = refs.firstIndex(where: { $0.pieces.contains { $0.page == i && $0.rect.contains(at) } }) else { return false }
        if cite.reference == k { cite.stay(); return true }
        cite.hide()
        cite.reference = k
        cite.tint.show(refs[k].pieces.filter { $0.page == i }.map { view.convert(pdf.convert($0.rect, from: page), from: pdf) }, night: inverted)
        cite.tintAt = pdf.scroller?.contentView.bounds.origin
        let wait = DispatchWorkItem { [weak self] in guard let self, self.cite.reference == k else { return }; self.showCited(k, on: page) }
        cite.waiting = wait
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: wait)
        return true
    }

    /// The citations' cards under the reference, or over it with more room there, at the citation card's scale and
    /// across the view's width as its card is.
    private func showCited(_ k: Int, on page: PDFPage) {
        cite.waiting = nil
        guard let doc = pdf.document, let window = view.window, let ref = cite.cited?[k] else { return }
        let entry = ref.pieces.filter { $0.page == doc.index(for: page) }.map { view.convert(pdf.convert($0.rect, from: page), from: pdf) }
        guard let first = entry.first else { return }
        let from = entry.dropFirst().reduce(first) { $0.union($1) }
        // FloatingCaption's type:.subheadline, 11 points on the Mac
        let font = NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .semibold)
        func wide(_ s: String) -> CGFloat { ceil((s as NSString).size(withAttributes: [.font: font]).width) + 2 * Frame.captionInset }
        let pageRoom = wide(String(localized: "Page \("000")")) + Frame.captionGap, card = 2 * Frame.floatingInset
        let below = from.minY - 6 - cardRoom.minY, above = cardRoom.maxY - (from.maxY + 6)
        let fit = CiteWork.Fit(scale: pdf.scaleFactor, room: view.bounds.width - leftInset - 2 * (8 + CitePopup.margin) - card - pageRoom,
                               height: max(below, above) - Frame.captionHeight, backing: window.backingScaleFactor, inverted: inverted)
        cite.work.cited(k, in: doc, fit: fit) { [weak self] drawn in
            guard let self, self.cite.reference == k, let drawn, !drawn.rows.isEmpty, self.pdf.document === doc else { return }
            let width = max(wide(drawn.count == 1 ? String(localized: "Cited once") : String(localized: "Cited \(drawn.count) times")) + Frame.captionGap + self.libraryButtonRoom,
                            drawn.rows.map { $0.size.width + card + Frame.captionGap + wide(String(localized: "Page \($0.label)")) }.max() ?? 0)
            let all = Frame.captionHeight + drawn.rows.reduce(0) { $0 + CitePopup.rowGap + $1.size.height + card }
            let placed = FloatingCard<EmptyView>.place(CGSize(width: width, height: all), by: from, in: self.cardRoom, shrinks: true)
            let height = placed.frame.height
            self.cite.frame = placed.frame.insetBy(dx: -CitePopup.margin, dy: -CitePopup.margin)
            self.cite.shownAt = self.pdf.scroller?.contentView.bounds.origin
            self.cite.from = from
            self.cite.show(drawn, column: height, night: self.inverted)
            self.askLibrary(drawn.text)
        }
    }

    /// Where a card may lie: the view less the column at its left, the bar at its top and a margin.
    var cardRoom: NSRect {
        NSRect(x: leftInset + 8, y: 8, width: view.bounds.width - 16 - leftInset, height: view.bounds.height - barInset - 12)
    }

    /// A click on one of the column's cards, a citation or a reference: there, through PDFKit's go(to:), so Ctrl-o
    /// comes back.
    func followCited(_ i: Int) {
        let rows = cite.model.rows
        cite.hide()
        guard i < rows.count, let page = pdf.document?.page(at: rows[i].jump.page) else { return }
        pdf.followLink(to: PDFDestination(page: page, at: rows[i].jump.point))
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
        if case .mention(_, let m) = ask, !m.pointed.isEmpty { showRange(ask); return }
        showOne(ask)
    }
    /// A range's references as a column of cards under the citation, or over it with more room there, as a reference's
    /// citations are shown; one reference found, its card alone.
    private func showRange(_ ask: CiteWork.Ask) {
        guard let doc = pdf.document, let window = view.window, let page = doc.page(at: ask.page) else { return }
        let from = view.convert(pdf.convert(ask.rect, from: page), from: pdf), card = 2 * Frame.floatingInset
        let beside = Frame.captionGap + libraryButtonRoom
        let below = from.minY - 6 - cardRoom.minY, above = cardRoom.maxY - (from.maxY + 6)
        let fit = CiteWork.Fit(scale: pdf.scaleFactor, room: view.bounds.width - leftInset - 2 * (8 + CitePopup.margin) - card - beside,
                               height: max(below, above), backing: window.backingScaleFactor, inverted: inverted)
        cite.work.range(ask, in: doc, fit: fit) { [weak self] drawn in
            guard let self, self.cite.ask == ask, self.pdf.document === doc else { return }
            guard let drawn, drawn.rows.count > 1 else { self.showOne(ask); return }
            let width = (drawn.rows.map(\.size.width).max() ?? 0) + card + beside
            let all = drawn.rows.reduce(-CitePopup.rowGap) { $0 + CitePopup.rowGap + $1.size.height + card }
            let placed = FloatingCard<EmptyView>.place(CGSize(width: width, height: all), by: from, in: self.cardRoom, shrinks: true)
            self.cite.frame = placed.frame.insetBy(dx: -CitePopup.margin, dy: -CitePopup.margin)
            self.cite.jump = drawn.rows.first?.jump
            self.cite.shownAt = self.pdf.scroller?.contentView.bounds.origin
            self.cite.from = from
            self.cite.show(drawn, column: placed.frame.height, night: self.inverted, references: true)
            self.askLibrary(rows: drawn.rows.map(\.text))
        }
    }
    private func showOne(_ ask: CiteWork.Ask) {
        guard let doc = pdf.document, let window = view.window else { return }
        let fit = CiteWork.Fit(scale: pdf.scaleFactor, room: view.bounds.width - leftInset - 2 * (8 + CitePopup.margin + Frame.floatingInset),
                               height: view.bounds.height, backing: window.backingScaleFactor, inverted: inverted)
        cite.work.answer(ask, in: doc, fit: fit) { [weak self] drawn in
            guard let self, self.cite.ask == ask, let drawn, let page = doc.page(at: ask.page), self.pdf.document === doc else { return }
            let size = drawn.size
            let card = CGSize(width: size.width + 2 * Frame.floatingInset, height: size.height + 2 * Frame.floatingInset)
            let link = self.view.convert(self.pdf.convert(ask.rect, from: page), from: self.pdf)
            // the page's capsule on the side away from the link: under the card shown under it, over the card shown
            // over it a reference's card keeps the row its library button comes into, which a page's capsule has
            let buttonRow = drawn.page == nil && self.library != nil
            let extra = drawn.page == nil && !buttonRow ? 0 : Frame.captionHeight + Frame.captionGap
            let placed = FloatingCard<EmptyView>.place(CGSize(width: card.width, height: card.height + extra), by: link, in: self.cardRoom)
            let over = placed.over
            self.cite.frame = placed.frame.insetBy(dx: -CitePopup.margin, dy: -CitePopup.margin)
            self.cite.jump = drawn.jump
            self.cite.shownAt = self.pdf.scroller?.contentView.bounds.origin
            self.cite.from = link
            self.cite.model.buttonRow = buttonRow
            self.cite.show(drawn.image, size: size, page: drawn.page, pageOnTop: over)
            if buttonRow { self.askLibrary(drawn.text) }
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
    /// A cited reference's entry, where it stands; how many times the text cites it.
    struct CitedRef { let pieces: [(page: Int, rect: CGRect)]; let count: Int }
    /// A citation's card: its lines drawn, the citation's boxes in the picture's points from its top left, the page's
    /// label, where a click goes. `text`: a range's reference's entry, for Papers' library.
    struct CitedRow { let image: NSImage; let size: CGSize; let tints: [CGRect]; let label: String; let jump: Jump; var text = "" }
    struct CitedDrawn { let rows: [CitedRow]; let count: Int; let text: String }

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
    /// The references the text cites, handed back on main once every page is read (nil if the file was read again
    /// meanwhile); each page a job of its own behind the cards. A document with no file has none.
    func cited(in doc: PDFDocument, then: @escaping ([CitedRef]?) -> Void) {
        guard let url = doc.documentURL else { then([]); return }
        for i in 0..<doc.pageCount { enqueue(card: false) { [weak self] in self?.search(url)?.readCitations(onPage: i) } }
        enqueue(card: false) { [weak self] in
            guard let s = self?.search(url), s.citationsRead else { DispatchQueue.main.async { then(nil) }; return }
            let refs = s.cited.map { c in CitedRef(pieces: c.entry.pieces.map { (s.doc.index(for: $0.page), $0.rect) }, count: c.citations.count) }
            DispatchQueue.main.async { then(refs) }
        }
    }
    /// The cards of a cited reference's citations, by its place in what `cited` handed back.
    func cited(_ k: Int, in doc: PDFDocument, fit: Fit, then: @escaping (CitedDrawn?) -> Void) {
        run(doc, { $0.citedCards(k, fit: fit) }, then)
    }
    /// The cards of a range's references, a citation's pointer on it (CiteSearch.range).
    func range(_ ask: Ask, in doc: PDFDocument, fit: Fit, then: @escaping (CitedDrawn?) -> Void) {
        run(doc, { $0.rangeCards(ask, fit: fit) }, then)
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
            let doc = reading.flatMap { SpaceWidths.document(data: $0, url: url) } ?? SpaceWidths.document(at: url); reading = nil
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

    /// A cited reference's citations as cards: each its lines with the line above and below, citations whose lines meet
    /// one card, at the citation card's scale.
    func citedCards(_ k: Int, fit: CiteWork.Fit) -> CiteWork.CitedDrawn? {
        guard k < cited.count else { return nil }
        let c = cited[k]
        var rows: [(page: Int, box: CGRect, lines: [CGRect])] = []
        for x in c.citations {
            let box = shown(x).insetBy(dx: -3, dy: -2)
            if let j = rows.lastIndex(where: { $0.page == x.page && $0.box.intersects(box) }) { rows[j].box = rows[j].box.union(box); rows[j].lines += x.lines }
            else { rows.append((x.page, box, x.lines)) }
        }
        let wide = rows.map(\.box.width).max() ?? 0
        let k = min(max(fit.scale * CiteWork.shrink, min(fit.scale, 1)), fit.room / max(wide, 1))
        var out: [CiteWork.CitedRow] = []
        for r in rows {
            guard let page = doc.page(at: r.page),
                  let d = Self.draw(r.lines, in: r.box, on: page, scale: k, backing: fit.backing, inverted: fit.inverted) else { continue }
            out.append(CiteWork.CitedRow(image: d.image, size: d.size, tints: d.tints,
                                         label: page.label ?? "\(r.page + 1)", jump: Jump(page: r.page, point: CGPoint(x: r.box.minX, y: r.box.maxY))))
        }
        return CiteWork.CitedDrawn(rows: out, count: c.citations.count, text: c.entry.text)
    }

    /// A range's references as cards, each its entry as the citation card draws it, at one scale; nil for fewer than two.
    func rangeCards(_ ask: Ask, fit: CiteWork.Fit) -> CiteWork.CitedDrawn? {
        guard let found = range(ask), found.count > 1 else { return nil }
        let white: CGFloat = 4   // page points of paper above and below the lines, as the citation card's
        let wide = found.flatMap { $0.entry.pieces.map(\.rect.width) }.max() ?? 0
        let k = min(max(fit.scale * CiteWork.shrink, min(fit.scale, 1)), fit.room / max(wide, 1))
        var rows: [CiteWork.CitedRow] = []
        for f in found {
            let w = f.entry.pieces.map(\.rect.width).max() ?? 0, tall = f.entry.pieces.reduce(2 * white) { $0 + $1.rect.height }
            guard let jump = f.jump, let image = Self.draw(f.entry, scale: k * fit.backing, white: white, inverted: fit.inverted) else { continue }
            rows.append(CiteWork.CitedRow(image: image, size: CGSize(width: w * k, height: tall * k), tints: [], label: "", jump: jump, text: f.entry.text))
        }
        return CiteWork.CitedDrawn(rows: rows, count: rows.count, text: rows.map(\.text).joined(separator: "\n"))
    }

    /// Lines of a page as a card shows them: `box` drawn at `scale` points a page point, the paper the citation card
    /// keeps above and below it, and the lines' boxes in the picture's points from its top left, for the tint.
    static func draw(_ lines: [CGRect], in box: CGRect, on page: PDFPage, scale k: CGFloat, backing: CGFloat, inverted: Bool) -> (image: NSImage, size: CGSize, tints: [CGRect])? {
        let white: CGFloat = 4   // page points of paper above and below the lines, as the citation card's
        guard let image = draw(CiteFinder.Entry(pieces: [(page, box)], text: ""), scale: k * backing, white: white, inverted: inverted) else { return nil }
        let tints = lines.map { CGRect(x: ($0.minX - box.minX) * k, y: (box.maxY + white - $0.maxY) * k, width: $0.width * k, height: $0.height * k) }
        return (image, CGSize(width: box.width * k, height: (box.height + 2 * white) * k), tints)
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
