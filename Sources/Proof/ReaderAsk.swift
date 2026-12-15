// What Proof's reader gives a Chat: the words selected, a scanned page's lines and an area drawn with Option and a
// drag, each as what goes with the next question; Ask by the mark bar or the area's box. Proof's own window's (its Chat
// pane) and Papers' reader's (the paper card's Chat); not in the public Proof, which has no Chat. The host says where
// pictures are kept and what Ask opens.
import AppKit
import PDFKit
import ProofCore
import SwiftUI

enum ReaderAsk {
    /// The words selected as what goes with a question, as Slides' picks go: a chip with the page and their start, the
    /// agent told the page and the words (the first 2,000 characters).
    static func context(_ words: String, page: Int, picture: String? = nil) -> ChatContext {
        let short = words.count > 40 ? words.prefix(40).trimmingCharacters(in: .whitespaces) + "…" : words
        let chip = ChatChip(text: String(localized: "p. \(page) · “\(short)”", comment: "A chat's chip: the words selected in the PDF, their page and their start"), picture: picture)
        let told = picture == nil ? "selected on page \(page): “" : "selected on page \(page), a scanned page (its picture attached; the words as recognised, maybe wrongly): “"
        return ChatContext(chips: [chip], told: told + String(words.prefix(2000)) + "”")
    }
    /// An area drawn, as what goes with a question: a chip with its picture, the agent told what it is.
    static func area(page: Int, picture: String) -> ChatContext {
        ChatContext(chips: [ChatChip(text: String(localized: "p. \(page) · area", comment: "A chat's chip: an area the reader drew a box around, its page"), picture: picture)],
                    told: "an area of page \(page) the reader drew a box around, its picture attached")
    }
    /// The prompt offered while words are selected or an area drawn, sent with them.
    static var explain: ChatPrompts.Prompt { ChatPrompts.Prompt(id: String(localized: "Explain this"), words: "Explain this.") }
}

/// Ask, a capsule of its own by the mark bar: smaller than the bar (24 tall against its 30, its words 12), the bar's
/// glass, its left edge the bar's, on the bar's side away from the words (under a bar below them, over one above), so
/// it never covers them. Pressed: the host's Chat opened on the words selected, its field given the keys. Formed and
/// taken away with the bar, as the bar is (MarkBar).
final class AskBar: NSView {
    let model = AskModel()
    private lazy var host: NSHostingView<ModifiedContent<AskGlassView, TintedGlassRoot>> = {
        let h = NSHostingView(rootView: AskGlassView(model: model).modifier(TintedGlassRoot()))
        h.sizingOptions = []; h.safeAreaRegions = []
        return h
    }()
    static let height: CGFloat = 24, size: CGFloat = 12
    /// Its width: its ends, the symbol and the word with the gap between them, each measured as drawn.
    static var width: CGFloat {
        let word = (String(localized: "Ask") as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: .semibold)]).width
        let symbol = NSImage(systemSymbolName: "sparkle", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: .semibold))?.size.width ?? 14
        return ceil(8 * 2 + symbol + 4 + word + 2)
    }
    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: AskBar.width, height: AskBar.height))
        host.frame = bounds; host.autoresizingMask = [.width, .height]
        addSubview(host)
    }
    func show(_ on: Bool, animated: Bool = true) {
        guard on != model.on else { return }
        let motion: Animation? = !animated || window == nil ? nil : MarkBar.motion(on)
        var t = Transaction(animation: motion)
        t.disablesAnimations = motion == nil
        withTransaction(t) { model.on = on }
    }
    /// Beside the bar: under it when the bar is under the words (its middle below theirs), else over it.
    func place(by bar: NSRect, words: NSRect) {
        let under = bar.midY < words.midY
        setFrameOrigin(NSPoint(x: bar.minX, y: under ? bar.minY - 6 - frame.height : bar.maxY + 6))
    }
    /// Under an area's box, its left edge the box's; over it where the view has no room below.
    func place(under box: NSRect, in room: NSRect) {
        let below = box.minY - 6 - frame.height
        setFrameOrigin(NSPoint(x: max(8, min(box.minX, room.width - frame.width - 8)), y: below >= 4 ? below : box.maxY + 6))
    }
    override func hitTest(_ p: NSPoint) -> NSView? { model.on ? super.hitTest(p) : nil }
    required init?(coder: NSCoder) { fatalError("made in code") }
}

@MainActor final class AskModel: ObservableObject {
    @Published var on = false
    var onAsk: () -> Void = {}
}

struct AskGlassView: View {
    @ObservedObject var model: AskModel
    var body: some View {
        GlassGroup(spacing: 0) {
            ZStack(alignment: .leading) {
                Color.clear
                if model.on {
                    Button { model.onAsk() } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "sparkle").font(.system(size: AskBar.size, weight: .semibold))
                            Text("Ask").font(.callout.weight(.semibold))
                        }
                        .padding(.horizontal, 8).frame(height: AskBar.height).contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "Ask the Chat about the words selected"))
                    .appGlass(in: Capsule(), interactive: true)
                    .glassTransition(.materialize)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .ignoresSafeArea()
    }
}

/// An area drawn with Option and a drag where the reader asks: a figure, an equation, anything without words to select.
/// Its box stays on the page, Ask under it, until a press without Option, Esc, a selection, or the question sent; its
/// picture, at twice the page's size, goes with the Chat's next question. Where there is no Chat (a build) Option and a
/// drag is PDFKit's.
extension Reader {
    func drawArea(_ e: NSEvent) -> Bool {
        guard asks, canMark, let window = view.window else { return false }
        let start = pdf.convert(e.locationInWindow, from: nil)
        guard let page = pdf.page(for: start, nearest: false), let doc = pdf.document else { return false }
        clearArea(); pdf.clearSelection()
        let a = pdf.convert(start, to: page)
        var r = CGRect(origin: a, size: .zero)
        window.trackEvents(matching: [.leftMouseDragged, .leftMouseUp], timeout: .infinity, mode: .eventTracking) { [weak self] ev, stop in
            guard let self, let ev else { stop.pointee = true; return }
            let b = self.pdf.convert(self.pdf.convert(ev.locationInWindow, from: nil), to: page)
            r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            self.showArea(page, r)
            if ev.type == .leftMouseUp { stop.pointee = true }
        }
        takeArea(page, r, in: doc)
        return true
    }
    /// The area drawn kept: its box, Ask under it, its picture to the host; too small to mean one, put away.
    func takeArea(_ page: PDFPage, _ r: CGRect, in doc: PDFDocument) {
        guard r.width > 8, r.height > 8, let png = Self.picture(of: r, on: page, margin: false) else { clearArea(); return }
        area = (page, r)
        showArea(page, r)
        askBar.place(under: areaBox.frame, in: view.bounds)
        askBar.show(true)
        onArea(png, doc.index(for: page) + 1)
    }
    func showArea(_ page: PDFPage, _ r: CGRect) {
        areaBox.frame = view.convert(pdf.convert(r, from: page), from: pdf)
        areaBox.isHidden = false
    }
    func positionArea() {
        guard let (page, r) = area else { return }
        showArea(page, r)
        askBar.place(under: areaBox.frame, in: view.bounds)
    }
    func clearArea() {
        guard area != nil || !areaBox.isHidden else { return }
        area = nil; areaBox.isHidden = true
        if !bar.isShown { askBar.show(false) }
    }
}

/// The area's box: a dashed line in the app's colour on a faint wash of it, taking no click.
extension Reader {
    /// The words lit for a moment where they are, as the line \lv shows; false when they are not in the PDF.
    @discardableResult func showCite(_ c: ChatCite) -> Bool {
        if c.wholePage {
            guard let doc = pdf.document, doc.pageCount > 0, let page = doc.page(at: min(max(c.page - 1, 0), doc.pageCount - 1)) else { NSSound.beep(); return false }
            let left = pdf.shownPage?.0
            pdf.markJump(); pdf.go(to: page)
            if let left { linkJumped(from: left) }
            return true
        }
        guard let doc = pdf.document, let sel = Quotes.find(c, in: doc).first, let page = sel.pages.first else { NSSound.beep(); return false }
        let box = sel.bounds(for: page)
        if !pdf.inView(box, on: page) {
            let left = pdf.shownPage?.0
            pdf.markJump(); pdf.reveal(box, on: page)
            if let left { linkJumped(from: left) }
        }
        let marks = sel.selectionsByLine().compactMap { line -> PDFAnnotation? in
            guard line.pages.first == page else { return nil }
            let m = PDFAnnotation(bounds: line.bounds(for: page).insetBy(dx: -3, dy: -1), forType: .highlight, withProperties: nil)
            m.color = Look.mark; m.userName = Marks.flash; return m
        }
        marks.forEach(page.addAnnotation)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { marks.forEach(page.removeAnnotation) }
        return true
    }
}

final class AreaBox: NSView {
    private let line = CAShapeLayer()
    init() {
        super.init(frame: .zero)
        wantsLayer = true; isHidden = true
        line.fillColor = NSColor.controlAccentColor.withAlphaComponent(0.08).cgColor
        line.strokeColor = NSColor.controlAccentColor.cgColor
        line.lineWidth = 1.5; line.lineDashPattern = [5, 3]
        layer?.addSublayer(line)
    }
    override func layout() { super.layout(); line.frame = bounds; line.path = CGPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), cornerWidth: 3, cornerHeight: 3, transform: nil) }
    override var frame: NSRect { didSet { needsLayout = true } }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    required init?(coder: NSCoder) { fatalError("made in code") }
}
