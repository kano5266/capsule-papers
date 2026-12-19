// highlights, underlines and notes saved into the PDF as standard annotations, which Preview, Zotero and Capsule Note
// read; Preview's keys, in Tools › Annotate: ⌃⌘H, ⌃⌘U, ⌃⌘N
import AppKit
import PDFKit
import SwiftUI
import ProofCore

// ---------- a colour's dot, for AppKit ----------

extension Tone {
    /// for an AppKit button, drawn as ToneDot is; the same size chosen or not
    func dot(_ size: CGFloat, chosen: Bool = false) -> NSImage {
        let pad: CGFloat = 4, whole = size + pad * 2
        return NSImage(size: NSSize(width: whole, height: whole), flipped: false) { _ in
            let r = NSRect(x: pad, y: pad, width: size, height: size)
            self.color.setFill(); NSBezierPath(ovalIn: r).fill()
            NSColor.black.withAlphaComponent(0.18).setStroke(); let edge = NSBezierPath(ovalIn: r.insetBy(dx: 0.25, dy: 0.25)); edge.lineWidth = 0.5; edge.stroke()
            if chosen { self.pen.setStroke(); let o = NSBezierPath(ovalIn: NSRect(x: 1, y: 1, width: whole - 2, height: whole - 2)); o.lineWidth = 2; o.stroke() }
            return true
        }
    }
}

// ---------- the bar over a selection ----------

/// The five colours, then the kind they make, Highlight or Underline, the kind kept. Its parts made as Capsule Slides'
/// diff bar's. Formed and taken away by SwiftUI's.materialize, the way the editor brings vim's footer, since AppKit's
/// glass has no transition of its own.
final class MarkBar: NSView {
    /// in points
    struct Metrics { var height: CGFloat, dot: CGFloat, dotRoom: CGFloat, symbol: CGFloat, symbolRoom: CGFloat, ends: CGFloat, line: CGFloat, weight: Font.Weight }
    static let metrics = Metrics(height: 30, dot: 16, dotRoom: 26, symbol: 13, symbolRoom: 28, ends: 7, line: 16, weight: .semibold)
    /// the separator with its gaps, 6 before and 4 after
    static var width: CGFloat { let m = metrics; return m.ends * 2 + m.dotRoom * CGFloat(Tone.allCases.count) + 6 + 1 + 4 + m.symbolRoom * 2 }
    var onTone: ((Tone) -> Void)? { get { model.onTone } set { model.onTone = newValue } }
    var kind: MarkKind { get { model.kind } set { model.kind = newValue } }
    /// a SwiftUI row inside SwiftUI's glass: SwiftUI forms its own views with the glass but not an AppKit view inside
    /// it, whose symbols are drawn small until the glass has formed
    let model = BarModel()
    private lazy var host: NSHostingView<ModifiedContent<BarGlassView, TintedGlassRoot>> = {
        let h = NSHostingView(rootView: BarGlassView(model: model).modifier(TintedGlassRoot()))   // the reader's, outside the frame: Proof's glass set here too
        h.sizingOptions = []   // no constraints of its own: the bar's size is its measures'
        h.safeAreaRegions = []
        return h
    }()
    /// shown, or coming
    var isShown: Bool { model.on }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: MarkBar.width, height: MarkBar.metrics.height))
        host.frame = bounds; host.autoresizingMask = [.width, .height]
        addSubview(host)
    }
    static let slow = 1.0
    static func motion(_ on: Bool) -> Animation { Frame.glassMotion(on).speed(1 / slow) }
    func show(_ on: Bool, animated: Bool = true) {
        guard on != model.on else { return }
        let motion: Animation? = !animated || window == nil ? nil : MarkBar.motion(on)
        var t = Transaction(animation: motion)
        t.disablesAnimations = motion == nil
        withTransaction(t) { model.on = on; if !on { model.over = nil } }
    }
    override func hitTest(_ p: NSPoint) -> NSView? { model.on ? super.hitTest(p) : nil }
    required init?(coder: NSCoder) { fatalError("the bar is made in code") }
}

/// `over`: the five colours 0 to 4, the kinds 5 and 6; set by the check hook too, as a capture cannot move the pointer
@MainActor final class BarModel: ObservableObject {
    @Published var on = false
    @Published var kind = MarkKind.last { didSet { MarkKind.last = kind } }
    @Published var over: Int?
    var onTone: ((Tone) -> Void)?
}

struct BarGlassView: View {
    @ObservedObject var model: BarModel
    var body: some View {
        GlassGroup(spacing: 0) {
            ZStack {
                Color.clear
                if model.on {
                    BarRow(model: model)
                        .frame(width: MarkBar.width, height: MarkBar.metrics.height)
                        .appGlass(in: Capsule(), interactive: true)
                        .glassTransition(.materialize)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea()
    }
}

/// each a plain button drawing its own state, as Slides' diff bar's parts do (PageDiff.Part)
struct BarRow: View {
    @ObservedObject var model: BarModel
    var body: some View {
        let m = MarkBar.metrics
        HStack(spacing: 0) {
            ForEach(Array(Tone.allCases.enumerated()), id: \.offset) { i, t in
                part(i, help: t.title, width: m.dotRoom) { model.onTone?(t) } label: { ToneDot(tone: t) }
            }
            Divider().frame(height: m.line).padding(.leading, 6).padding(.trailing, 4)
            /* the kinds' chosen tint one shape moving between them, on the sidebar switch's spring (GlassSwitch) */
            HStack(spacing: 0) {
                ForEach(Array(([(MarkKind.highlight, "highlighter", "Highlight"), (.underline, "underline", "Underline")] as [(MarkKind, String, LocalizedStringResource)]).enumerated()), id: \.offset) { i, k in
                    part(5 + i, help: k.2, width: m.symbolRoom) { model.kind = k.0 } label: {
                        Image(systemName: k.1).font(.system(size: m.symbol, weight: m.weight)).foregroundStyle(.primary)
                    }
                    .accessibilityAddTraits(model.kind == k.0 ? .isSelected : [])
                }
            }
            .background(alignment: .leading) {
                KindTint().offset(x: model.kind == .underline ? m.symbolRoom : 0)
                    .animation(.spring(duration: 0.3 * MarkBar.slow, bounce: 0.2), value: model.kind)
                    .allowsHitTesting(false)
            }
        }
        .padding(.horizontal, m.ends)
    }
    private func part<L: View>(_ n: Int, help: LocalizedStringResource, width: CGFloat, chosen: Bool = false, _ action: @escaping () -> Void, @ViewBuilder label: () -> L) -> some View {
        Button(action: action) { label().frame(width: width, height: MarkBar.metrics.height).contentShape(Rectangle()) }
            .buttonStyle(BarFill(over: model.over == n, chosen: chosen))
            .onHover { model.over = $0 ? n : (model.over == n ? nil : model.over) }
            .help(Text(help))
            .accessibilityLabel(Text(help))
    }
}

struct KindTint: View {
    var body: some View {
        let m = MarkBar.metrics, d = min(m.symbolRoom, m.height) - 4
        ChosenGlass().frame(width: d, height: d).frame(width: m.symbolRoom, height: m.height)
    }
}

/// A chosen part's ground everywhere in Proof's bars: the sidebar switch's tinted glass. In a window not in use macOS
/// draws the tint neutral, as every glass tint.
struct ChosenGlass: View {
    @Environment(\.appColour) private var colour   // set at Proof's roots (ProofFrame.swift, TintedGlassRoot)
    var body: some View { Circle().fill(.clear).rimmedGlass(TintedGlass.chosenGlass(colour), in: Circle()) }
}

/// drawn as the apps' Settings › Colour row draws its circles
struct ToneDot: View {
    let tone: Tone
    var chosen = false
    var pen = false   // the colour's pen, for a tool that draws in it (the rail's pen, area and text): what is drawn is what is shown
    var body: some View {
        Circle().fill(Color(nsColor: pen ? tone.pen : tone.color)).overlay(Circle().strokeBorder(.black.opacity(0.18), lineWidth: 0.5))
            .frame(width: MarkBar.metrics.dot, height: MarkBar.metrics.dot).padding(4)
            .overlay { if chosen { Circle().strokeBorder(Color(nsColor: tone.pen), lineWidth: 2) } }
    }
}

struct BarFill: ButtonStyle {
    let over: Bool, chosen: Bool
    func makeBody(configuration c: Configuration) -> some View {
        c.label.background {
            GeometryReader { g in
                let d = min(g.size.width, g.size.height) - 4
                ZStack {
                    if chosen { ChosenGlass().frame(width: d, height: d) }
                    Circle().fill(Color.primary.opacity(c.isPressed ? 0.16 : over ? 0.09 : 0)).frame(width: d, height: d)
                }
                .frame(width: g.size.width, height: g.size.height)
            }
        }
    }
}

// ---------- over the page: the links' tint and the picked one's handles ----------

/// PDFKit's page overlays, so what is drawn scrolls and zooms with the page; set before the document, since PDFKit
/// never asks an overlay provider set after it
final class Signs: NSObject, PDFPageOverlayViewProvider {
    weak var reader: Reader?
    private var shown: [ObjectIdentifier: SignsView] = [:]
    func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> NSView? {
        let i = page.document.map { $0.index(for: page) } ?? -1
        let v = SignsView(page: page, reader: reader, seed: Signs.carryTints ? kept[i] : nil); shown[ObjectIdentifier(page)] = v; return v
    }
    /// Each page's links and mentions as last found, by page index: a reload's new page drawn with them at once, until
    /// its own are found a moment later (at 60 frames a second, the tints are missing for one frame on a reload).
    static var carryTints = false
    private var kept: [Int: (mentions: [LinkFinder.Mention], links: [[CGRect]])] = [:]
    func keep(_ i: Int, _ mentions: [LinkFinder.Mention], _ links: [[CGRect]]) { kept[i] = (mentions, links) }
    /// another file read in the reader (Reader.switchFile)
    func forget() { kept = [:]; shown = [:] }
    /// what a build changed, by page index, in the page's points
    private(set) var flash: (rects: [Int: [CGRect]], start: Date)?
    private var flashTimer: Timer?
    static let flashHold: TimeInterval = 0.5, flashFade: TimeInterval = 1.0
    func flash(_ rects: [Int: [CGRect]]) {
        flash = (rects, Date()); flashTimer?.invalidate()
        flashTimer = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self, let f = self.flash else { t.invalidate(); return }
                if Date().timeIntervalSince(f.start) > Signs.flashHold + Signs.flashFade { self.flash = nil; t.invalidate() }
                self.redraw()
            }
        }
    }
    var flashAlpha: CGFloat {
        guard let f = flash else { return 0 }
        let t = Date().timeIntervalSince(f.start) - Signs.flashHold
        if t <= 0 { return 1 }
        let k = min(1, t / Signs.flashFade); return CGFloat(1 - k * k * (3 - 2 * k))
    }
    func pdfView(_ view: PDFView, willEndDisplayingOverlayView overlayView: NSView, for page: PDFPage) { shown[ObjectIdentifier(page)] = nil }
    func refresh() { shown.values.forEach { $0.refresh() } }
    /// with nothing read again
    func redraw() { shown.values.forEach { $0.needsDisplay = true } }
    private var settings: NSObjectProtocol?
    override init() {
        super.init()
        settings = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, Signs.marking != self.wasMarking else { return }
            self.wasMarking = Signs.marking; self.redraw()
        }
    }
    deinit { if let s = settings { NotificationCenter.default.removeObserver(s) } }
    private var wasMarking = Signs.marking
    /// Settings, Pages
    static var marking: Bool { UserDefaults.standard.object(forKey: "markMentions") as? Bool ?? true }
    /// for Click with keyboard's labels; none yet while the page is still read
    func mentions(on page: PDFPage) -> [LinkFinder.Mention] { shown[ObjectIdentifier(page)]?.mentions ?? [] }
}

final class SignsView: NSView {
    let page: PDFPage
    weak var reader: Reader?
    private(set) var noted: [PDFAnnotation] = []
    /// with no link, that find what they name (CiteWork.marks); found whether marked or not, for Click with keyboard's labels
    private(set) var mentions: [LinkFinder.Mention] = []
    /// inside the PDF, a box a line each, marked as the mentions are: one sign for what opens a card
    private(set) var links: [[CGRect]] = []
    /// PDFKit draws a page's overlay in the page's own points and scales it: a size given on the screen is divided by this.
    private var scale: CGFloat { max(reader?.pdf.scaleFactor ?? 1, 0.01) }
    private var zooming: NSObjectProtocol?
    init(page: PDFPage, reader: Reader?, seed: (mentions: [LinkFinder.Mention], links: [[CGRect]])? = nil) {
        self.page = page; self.reader = reader
        if let seed { mentions = seed.mentions; links = seed.links }
        super.init(frame: .zero)
        zooming = NotificationCenter.default.addObserver(forName: .PDFViewScaleChanged, object: reader?.pdf, queue: .main) { [weak self] _ in
            self?.needsDisplay = true
        }
        refresh()
    }
    deinit { if let z = zooming { NotificationCenter.default.removeObserver(z) } }
    required init?(coder: NSCoder) { fatalError("made in code") }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    func refresh() {
        noted = page.annotations.filter { Marks.isMark($0) && Marks.hasNote($0) }
        needsLayout = true; needsDisplay = true
        guard let reader, let doc = reader.pdf.document, page.document === doc else { mentions = []; links = []; return }
        let i = doc.index(for: page)
        reader.cite.work.marks(onPage: i, in: doc) { [weak self] found, links in
            guard let self, self.page.document === self.reader?.pdf.document else { return }
            self.mentions = found; self.links = links; self.needsDisplay = true
            self.reader?.signs.keep(i, found, links)
        }
    }
    /// half the hover's; deeper at night, since the page's filter turns it with the page
    override func draw(_ dirty: NSRect) {
        let px = 1 / scale   // a point on the screen, in the overlay's points
        if Signs.marking, !mentions.isEmpty || !links.isEmpty {
            let box = page.bounds(for: .cropBox), k = bounds.width / max(box.width, 1)
            AppColour.chosen().toneNS.withAlphaComponent(reader?.inverted == true ? 0.22 : 0.10).setFill()
            for r in mentions.flatMap({ $0.lines.isEmpty ? [$0.rect] : $0.lines }) + links.flatMap({ $0 }) {
                let b = CGRect(x: (r.minX - box.minX) * k, y: (r.minY - box.minY) * k, width: r.width * k, height: r.height * k).insetBy(dx: -2 * px, dy: -1 * px)
                NSBezierPath(roundedRect: b, xRadius: 3 * px, yRadius: 3 * px).fill()
            }
        }
        if Signs.marking { drawAuthors() }
        drawFlash()
        drawPick()   // what the tools drew, picked: its selection and handles (Selected.swift)
    }
    /// multiplied into the page so the text stays black
    private func drawFlash() {
        guard let signs = reader?.signs, let doc = page.document, let rects = signs.flash?.rects[doc.index(for: page)], !rects.isEmpty,
              let ctx = NSGraphicsContext.current else { return }
        let px = 1 / scale, box = page.bounds(for: .cropBox), k = bounds.width / max(box.width, 1)
        ctx.saveGraphicsState(); ctx.compositingOperation = .multiply
        DiffView.written.withAlphaComponent(signs.flashAlpha).setFill()
        for r in rects {
            let b = CGRect(x: (r.minX - box.minX) * k, y: (r.minY - box.minY) * k, width: max(r.width, 2) * k, height: r.height * k).insetBy(dx: -2 * px, dy: -1 * px)
            NSBezierPath(roundedRect: b, xRadius: 3 * px, yRadius: 3 * px).fill()
        }
        ctx.restoreGraphicsState()
    }
}

// ---------- a mark's note on the page: a glass bubble on hover ----------

/// The page shows no sign of a note at rest, the sidebar's Highlights and Notes keeping the overview: the pointer
/// resting on a noted mark where a click would open its note brings this bubble at the mark's top right, so the hover
/// shows what a click brings.
final class NoteHover: NSView {
    let model = NoteHoverModel()
    static let side: CGFloat = 24
    static let rest: TimeInterval = 0.09   // the pointer's rest on a mark before it comes: a pointer passing lights nothing
    static let grace: TimeInterval = 0.22   // its stay once the pointer is off the mark, so the pointer can reach it
    /// nil while away
    private(set) var mark: (PDFAnnotation, PDFPage)?
    private(set) var inside = false
    var onInside: () -> Void = {}
    private lazy var host: NSHostingView<ModifiedContent<NoteHoverGlass, TintedGlassRoot>> = {
        let h = NSHostingView(rootView: NoteHoverGlass(model: model).modifier(TintedGlassRoot()))
        h.sizingOptions = []; h.safeAreaRegions = []
        return h
    }()
    var isShown: Bool { model.on }
    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: NoteHover.side, height: NoteHover.side))
        host.frame = bounds; host.autoresizingMask = [.width, .height]
        addSubview(host)
    }
    required init?(coder: NSCoder) { fatalError("made in code") }
    /// moved to another mark at once while shown; nil, taken away
    func show(_ m: (PDFAnnotation, PDFPage)?) {
        mark = m
        if m == nil { inside = false }
        guard (m != nil) != model.on else { return }
        withTransaction(Transaction(animation: window == nil ? nil : MarkBar.motion(m != nil))) { model.on = m != nil }
    }
    /// in its page's points
    static func corner(_ a: PDFAnnotation) -> CGPoint {
        if Marks.isMark(a), let l = Marks.lines(a).first { return CGPoint(x: l.maxX, y: l.maxY) }
        let r = Drawn.shown(a)
        switch a.type {
        case "Circle": return CGPoint(x: a.bounds.midX + a.bounds.width / 2 * 0.7071, y: a.bounds.midY + a.bounds.height / 2 * 0.7071)
        case "Line":
            let s = CGPoint(x: a.bounds.minX + a.startPoint.x, y: a.bounds.minY + a.startPoint.y), e = CGPoint(x: a.bounds.minX + a.endPoint.x, y: a.bounds.minY + a.endPoint.y)
            return s.y > e.y || (s.y == e.y && s.x > e.x) ? s : e
        default: return CGPoint(x: r.maxX, y: r.maxY)
        }
    }
    private var area: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let a = area { removeTrackingArea(a) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(a); area = a
    }
    override func mouseEntered(with e: NSEvent) { guard model.on else { return }; inside = true; onInside() }
    override func mouseExited(with e: NSEvent) { guard inside else { return }; inside = false; onInside() }
    override func hitTest(_ p: NSPoint) -> NSView? { model.on ? super.hitTest(p) : nil }
}

@MainActor final class NoteHoverModel: ObservableObject {
    @Published var on = false
    var onOpen: () -> Void = {}
}

struct NoteHoverGlass: View {
    @ObservedObject var model: NoteHoverModel
    var body: some View {
        GlassGroup(spacing: 0) {
            ZStack {
                Color.clear
                if model.on {
                    Button { model.onOpen() } label: {
                        Image(systemName: "text.bubble").font(.system(size: 12, weight: MarkBar.metrics.weight)).foregroundStyle(.primary)
                            .frame(width: NoteHover.side, height: NoteHover.side).contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(LocalizedStringResource("Note", comment: "A mark's note")))
                    .appGlass(in: Circle(), interactive: true)
                    .glassTransition(.materialize)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea()
    }
}

extension Reader {
    /// Not a sticky note, which is all note, nor a text, whose words are its contents; not the one picked or open,
    /// whose bar or popover is out.
    func notedMark(at p: NSPoint) -> (PDFAnnotation, PDFPage)? {
        guard let page = pdf.page(for: p, nearest: false) else { return nil }
        let at = pdf.convert(p, to: page)
        var found: PDFAnnotation?
        switch target(at: p) {
        case .mark(let a, _) where a.type != "Text" && a.type != "FreeText": found = a
        case .page where pdf.tool == nil && page.annotation(at: at)?.type != "Link": found = Marks.at(at, on: page)
        default: break
        }
        guard let a = found, Marks.hasNote(a), a !== pickedMark?.0, a !== noteMark?.0 else { return nil }
        return (a, page)
    }
    /// `q` kept, so that a scroll asks again what is under it; nil on a press or out of the view, the bubble taken away
    /// at once
    func hoverNote(window q: NSPoint?) {
        hoverAt = q
        hoverLater?.cancel(); hoverLater = nil
        guard let q, pdf.document != nil else { noteHover.show(nil); return }
        let p = pdf.convert(q, from: nil)
        let under = NSEvent.pressedMouseButtons == 0 && pdf.bounds.contains(p) ? notedMark(at: p) : nil
        if let u = under, u.0 === noteHover.mark?.0 { placeNoteHover(); return }
        if under == nil, noteHover.inside { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, under != nil || !self.noteHover.inside else { return }
            self.noteHover.show(under); self.placeNoteHover()
        }
        hoverLater = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (under == nil ? NoteHover.grace : NoteHover.rest), execute: work)
    }
    /// as a badge sits on an icon's corner; kept in the view, under the header's buttons
    func placeNoteHover() {
        guard let (a, page) = noteHover.mark else { return }
        let q = view.convert(pdf.convert(NoteHover.corner(a), from: page), from: pdf), s = NoteHover.side
        let x = min(max(4, q.x + 0.2 * s - s / 2), view.bounds.width - s - 4), y = min(max(4, q.y + 0.2 * s - s / 2), view.bounds.height - barInset - s - 4)
        noteHover.setFrameOrigin(NSPoint(x: x, y: y))
    }
    func openHoveredNote() {
        guard let (a, page) = noteHover.mark else { return }
        hoverLater?.cancel(); hoverLater = nil
        noteHover.show(nil)
        present(a, on: page)
    }
}

// ---------- the note: a mark's popover ----------

/// a click on a note popover's ground takes the keys from the words, and Delete or ⌦ there deletes the mark
final class NoteGround: NSView {
    var onDelete: (() -> Void)?
    override var acceptsFirstResponder: Bool { true }
    override func mouseDown(with e: NSEvent) { window?.makeFirstResponder(self) }
    override func keyDown(with e: NSEvent) {
        let k = e.charactersIgnoringModifiers?.unicodeScalars.first.map { Int($0.value) }
        if e.modifierFlags.intersection([.command, .control, .option]).isEmpty, k == 0x7f || k == NSDeleteFunctionKey { onDelete?(); return }
        super.keyDown(with: e)
    }
}

final class MarkNoteEditor: NSViewController, NSTextViewDelegate {
    let mark: PDFAnnotation, page: PDFPage
    weak var reader: Reader?
    let text = NSTextView()
    private var tones: [NSButton] = []
    private var isNote: Bool { mark.type == "Text" }
    private let placeholder = NSTextField(labelWithString: String(localized: "Note", comment: "Placeholder of a mark's note"))

    init(mark: PDFAnnotation, page: PDFPage, reader: Reader) {
        self.mark = mark; self.page = page; self.reader = reader
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("made in code") }

    override func loadView() {
        let v = NoteGround(frame: NSRect(x: 0, y: 0, width: 300, height: 150))
        v.onDelete = { [weak self] in self?.delete() }
        let scroll = NSScrollView(); scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        text.drawsBackground = false; text.font = .systemFont(ofSize: 13); text.isRichText = false; text.allowsUndo = true
        text.textContainerInset = NSSize(width: 0, height: 2); text.textContainer?.lineFragmentPadding = 0
        text.isVerticallyResizable = true; text.autoresizingMask = [.width]; text.textContainer?.widthTracksTextView = true
        text.string = mark.contents ?? ""; text.delegate = self
        if mark.type == "FreeText" { placeholder.stringValue = String(localized: "Text", comment: "Markup tool: text written on the page") }   // the words shown on the page, not a note about them
        scroll.documentView = text
        placeholder.textColor = .placeholderTextColor; placeholder.font = .systemFont(ofSize: 13); placeholder.translatesAutoresizingMaskIntoConstraints = false
        placeholder.isHidden = !text.string.isEmpty

        let foot = NSStackView(); foot.orientation = .horizontal; foot.spacing = 4; foot.translatesAutoresizingMaskIntoConstraints = false
        for (i, t) in Tone.allCases.enumerated() {
            let b = NSButton(image: t.dot(14), target: self, action: #selector(tone(_:))); b.isBordered = false; b.tag = i; b.toolTip = String(localized: t.title)
            tones.append(b); foot.addArrangedSubview(b)
        }
        let who = NSTextField(labelWithString: [mark.userName, mark.modificationDate.map { $0.formatted(date: .abbreviated, time: .omitted) }].compactMap { $0 }.joined(separator: " · "))
        who.textColor = .tertiaryLabelColor; who.font = .systemFont(ofSize: 11); who.lineBreakMode = .byTruncatingTail
        who.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let spring = NSView(); spring.setContentHuggingPriority(.init(1), for: .horizontal)
        let trash = NSButton(image: NSImage(systemSymbolName: "trash", accessibilityDescription: String(localized: "Delete"))!, target: self, action: #selector(delete))
        trash.isBordered = false; trash.contentTintColor = .secondaryLabelColor
        trash.toolTip = isNote || mark.type == "FreeText" ? String(localized: "Delete") : String(localized: "Delete Note", comment: "Tooltip and undo name: a mark's note taken away, the mark kept")
        foot.setCustomSpacing(12, after: tones.last!)
        [who, spring, trash].forEach(foot.addArrangedSubview)
        let line = NSBox(); line.boxType = .separator; line.translatesAutoresizingMaskIntoConstraints = false
        [scroll, placeholder, line, foot].forEach(v.addSubview)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: v.topAnchor, constant: 12), scroll.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 14),
            scroll.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -14), scroll.heightAnchor.constraint(equalToConstant: 84),
            placeholder.topAnchor.constraint(equalTo: scroll.topAnchor, constant: 2), placeholder.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            line.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 8), line.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 14), line.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -14),
            foot.topAnchor.constraint(equalTo: line.bottomAnchor, constant: 8), foot.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 12),
            foot.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -12), foot.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -10)
        ])
        view = v
        markTone()
    }
    override func viewDidAppear() { super.viewDidAppear(); view.window?.makeFirstResponder(text) }
    override func viewWillDisappear() {
        super.viewWillDisappear()
        if let e = NSApp.currentEvent, e.type == .leftMouseDown { reader?.noteClosedBy = e.timestamp }   // a click away closing it
    }
    override func viewDidDisappear() { super.viewDidDisappear(); reader?.noteClosed(mark, on: page) }
    private func markTone() {
        let now = Marks.tone(mark)
        for (i, t) in Tone.allCases.enumerated() { tones[i].image = t.dot(14, chosen: t == now) }
    }
    func textDidChange(_ n: Notification) { placeholder.isHidden = !text.string.isEmpty; reader?.setNote(mark, on: page, to: text.string) }
    @objc private func tone(_ b: NSButton) { reader?.setTone(mark, on: page, to: Tone.allCases[b.tag]); markTone() }
    /// the note first, the mark itself then the bar's to delete: one layer a press; a sticky note or a text deleted whole
    @objc fileprivate func delete() {
        guard let reader else { return }
        if isNote || mark.type == "FreeText" { reader.closeNote(); reader.remove([(mark, page)], name: Drawn.deleteName(mark)); return }
        reader.deleteNote(of: mark, on: page)
    }
    /// Esc closes it, as it closes a transient popover; this one is closed by Proof (Selected.swift, watchNote)
    func textView(_ v: NSTextView, doCommandBy s: Selector) -> Bool {
        guard s == #selector(NSResponder.cancelOperation(_:)) else { return false }
        reader?.closeNote(); return true
    }
    override func cancelOperation(_ sender: Any?) { reader?.closeNote() }
}

// ---------- the list: Highlights and Notes, the sidebar's third view ----------

enum MarkRow { case page(Int), mark(PDFAnnotation, PDFPage) }

/// as the Capsule apps' lists: a row chosen is the mark chosen, shown on the page with the keys left here
final class MarkList: NSTableView, NSTableViewDataSource, NSTableViewDelegate {
    private(set) var rows: [MarkRow] = []
    var onChoose: ((PDFAnnotation, PDFPage) -> Void)?   // a row chosen
    var onEnter: ((PDFAnnotation, PDFPage) -> Void)?   // Return or a double-click
    var onDelete: (() -> Void)?   // Delete on a chosen row
    var onLeave: (() -> Void)?
    private var quiet = false   // a row chosen by the page (choose), not by the reader: told to no one
    var marks: Int { rows.reduce(0) { if case .mark = $1 { return $0 + 1 }; return $0 } }

    func setUp() {
        let column = NSTableColumn(identifier: .init("mark")); column.resizingMask = .autoresizingMask
        addTableColumn(column)
        headerView = nil
        style = .sourceList
        floatsGroupRows = false   // a group row that floats draws a ground of its own, opaque on macOS 15
        selectionHighlightStyle = .none   // the mark chosen on the frame's glass (GlassRowView)
        usesAutomaticRowHeights = true
        dataSource = self; delegate = self
        target = self; doubleAction = #selector(entered)
    }
    func reload(_ doc: PDFDocument?) {
        rows = []
        if let doc { for i in 0..<doc.pageCount { if let p = doc.page(at: i) { let ms = Marks.onPage(p); if !ms.isEmpty { rows.append(.page(i + 1)); rows += ms.map { .mark($0, p) } } } } }
        quiet = true; reloadData(); quiet = false
    }
    func tableViewSelectionDidChange(_ n: Notification) {
        guard !quiet, selectedRow >= 0, case .mark(let a, let p) = rows[selectedRow] else { return }
        onChoose?(a, p)
    }
    func numberOfRows(in t: NSTableView) -> Int { rows.count }
    func tableView(_ t: NSTableView, rowViewForRow r: Int) -> NSTableRowView? { GlassRowView() }
    func tableView(_ t: NSTableView, isGroupRow r: Int) -> Bool { if case .page = rows[r] { return true }; return false }
    func tableView(_ t: NSTableView, shouldSelectRow r: Int) -> Bool { !self.tableView(t, isGroupRow: r) }
    func tableView(_ t: NSTableView, viewFor column: NSTableColumn?, row r: Int) -> NSView? {
        switch rows[r] {
        case .page(let n):
            let id = NSUserInterfaceItemIdentifier("pageHead")
            let c = t.makeView(withIdentifier: id, owner: nil) as? NSTableCellView ?? {
                let c = NSTableCellView(); c.identifier = id
                let l = NSTextField(labelWithString: ""); l.translatesAutoresizingMaskIntoConstraints = false; c.addSubview(l); c.textField = l
                NSLayoutConstraint.activate([l.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 2), l.centerYAnchor.constraint(equalTo: c.centerYAnchor)])
                return c
            }()
            c.textField?.stringValue = String(localized: "Page \(n)")
            return c
        case .mark(let a, let p):
            let id = NSUserInterfaceItemIdentifier("mark")
            let c = t.makeView(withIdentifier: id, owner: nil) as? MarkCell ?? { let c = MarkCell(); c.identifier = id; return c }()
            c.show(a, on: p, width: (column?.width ?? t.bounds.width) - 30, scale: t.window?.backingScaleFactor ?? 2)
            return c
        }
    }
    @objc func entered() {
        let r = clickedRow >= 0 ? clickedRow : selectedRow
        guard rows.indices.contains(r), case .mark(let a, let p) = rows[r] else { return }
        onEnter?(a, p)
    }
    /// as the page picks it, told to no one
    func choose(_ a: PDFAnnotation) {
        guard let r = rows.firstIndex(where: { if case .mark(let x, _) = $0 { return x === a }; return false }), r != selectedRow else { return }
        quiet = true; selectRowIndexes([r], byExtendingSelection: false); quiet = false
        scrollRowToVisible(r)
    }
    /// each mark row made, as it shows: its words, its picture's size, its note
    var cellsShown: [String] { (0..<numberOfRows).compactMap { (view(atColumn: 0, row: $0, makeIfNecessary: false) as? MarkCell)?.shown } }
    /// after a deletion, the list going on as the Finder's does
    func chooseRow(near r: Int) {
        let marks = rows.indices.filter { !tableView(self, isGroupRow: $0) }
        guard let next = marks.first(where: { $0 >= r }) ?? marks.last else { return }
        selectRowIndexes([next], byExtendingSelection: false); scrollRowToVisible(next)
    }
    private func step(_ by: Int) {
        var r = selectedRow
        repeat { r += by } while r >= 0 && r < rows.count && tableView(self, isGroupRow: r)
        guard r >= 0, r < rows.count else { return }
        selectRowIndexes([r], byExtendingSelection: false); scrollRowToVisible(r)
    }
    override func keyDown(with e: NSEvent) {
        let mods = e.modifierFlags.intersection([.command, .control, .option])
        guard mods.isEmpty, let k = e.charactersIgnoringModifiers else { super.keyDown(with: e); return }
        switch k {
        case "j": step(1)
        case "k": step(-1)
        case "\r": entered()
        case "\u{7f}", String(Character(UnicodeScalar(NSDeleteFunctionKey)!)): onDelete?()
        case "\u{1b}": onLeave?()
        default: super.keyDown(with: e)
        }
    }
}

final class MarkCell: NSTableCellView {
    private let tone = NSView(), quote = NSTextField(wrappingLabelWithString: ""), ink = NSImageView(), note = NSTextField(wrappingLabelWithString: "")
    private lazy var inkWidth = ink.widthAnchor.constraint(equalToConstant: 0)
    private lazy var inkHeight = ink.heightAnchor.constraint(equalToConstant: 0)
    init() {
        super.init(frame: .zero)
        tone.wantsLayer = true; tone.layer?.cornerRadius = 2
        ink.imageScaling = .scaleProportionallyUpOrDown
        // wrapped, the last line shown cut short: a tail truncation alone draws one line
        for (l, size) in [(quote, 13.0), (note, 12.0)] {
            l.maximumNumberOfLines = 3; l.lineBreakMode = .byWordWrapping; l.cell?.truncatesLastVisibleLine = true; l.font = .systemFont(ofSize: size)
        }
        note.textColor = .secondaryLabelColor
        quote.isSelectable = false; note.isSelectable = false
        let stack = NSStackView(views: [quote, ink, note]); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 4
        [tone, stack].forEach { $0.translatesAutoresizingMaskIntoConstraints = false; addSubview($0) }
        NSLayoutConstraint.activate([
            tone.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4), tone.widthAnchor.constraint(equalToConstant: 4),
            tone.topAnchor.constraint(equalTo: stack.topAnchor, constant: 1), tone.bottomAnchor.constraint(equalTo: stack.bottomAnchor, constant: -1),
            stack.leadingAnchor.constraint(equalTo: tone.trailingAnchor, constant: 10), stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 7), stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
            inkWidth, inkHeight
        ])
    }
    required init?(coder: NSCoder) { fatalError("made in code") }
    var shown: String {
        [quote.isHidden ? "" : quote.stringValue, ink.image.map { "ink \(Int($0.size.width))x\(Int($0.size.height))" } ?? "", note.isHidden ? "" : note.stringValue]
            .filter { !$0.isEmpty }.joined(separator: " | ")
    }
    func show(_ a: PDFAnnotation, on page: PDFPage, width: CGFloat, scale: CGFloat) {
        let t = Marks.tone(a), row = Marks.listed(a, on: page, scale: scale)
        tone.layer?.backgroundColor = (Marks.filled(a) ? t.color : t.pen).cgColor
        quote.stringValue = row.quote
        quote.isHidden = quote.stringValue.isEmpty
        ink.image = row.ink.map { NSImage(cgImage: $0, size: NSSize(width: CGFloat($0.width) / scale, height: CGFloat($0.height) / scale)) }
        // its own size, or the words' width where it is wider, its height following
        if let size = ink.image?.size {
            inkWidth.constant = min(size.width, max(60, width - 20)); inkHeight.constant = (inkWidth.constant * size.height / max(size.width, 1)).rounded()
        }
        ink.isHidden = row.ink == nil
        ink.setAccessibilityLabel(row.ink == nil ? nil : Drawn.title(a))
        note.stringValue = row.note
        note.isHidden = note.stringValue.isEmpty
        quote.preferredMaxLayoutWidth = max(60, width - 20); note.preferredMaxLayoutWidth = max(60, width - 20)
    }
}

// ---------- the reader's marks ----------

extension Reader {
    /// a build's PDF takes no marks: the next build writes it again
    var canMark: Bool { !hasSyncTeX }

    func updateBar() {
        let words = pdf.currentSelection?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // not over the match a search went to: that selection is the search's, not the reader's (ProofFind.swift)
        let on = canMark && !words.isEmpty && NSEvent.pressedMouseButtons == 0 && !pdf.selectingMatch
        if on { positionBar(coming: true) }   // in its place before it forms there
        bar.show(on)
        if on || area == nil { askBar.show(on && asks) }   // an area's Ask stays with its box
    }
    /// the end chosen as it comes and kept as the page moves
    func positionBar(coming: Bool = false) {
        guard coming || bar.isShown, let sel = pdf.currentSelection, let first = sel.pages.first, let last = sel.pages.last else { return }
        let lines = sel.selectionsByLine()
        let top = (lines.first { $0.pages.first === first } ?? sel).bounds(for: first)
        let bottom = (lines.last { $0.pages.first === last } ?? sel).bounds(for: last)
        let a = view.convert(pdf.convert(top, from: first), from: pdf), z = view.convert(pdf.convert(bottom, from: last), from: pdf)
        if coming { selectionBarAtEnd = nearerEnd(first: a, last: z) }
        bar.setFrameOrigin(wordsBar(bar.frame.size, first: a, last: z, atEnd: selectionBarAtEnd))
        askBar.place(by: bar.frame, words: a.union(z))
    }
    /// with no pointer, as after keys extending a selection, the end
    func nearerEnd(first: NSRect, last: NSRect) -> Bool {
        guard let p = pdf.pointer.map({ view.convert($0, from: pdf) }) else { return true }
        return hypot(p.x - last.maxX, p.y - last.midY) < hypot(p.x - first.minX, p.y - first.midY)
    }
    /// `first` and `last`: a mark's first and last lines, or a box's top and bottom edges, in the view's points. Beside
    /// the mark and never over it; the other side where the window has no room.
    func wordsBar(_ s: NSSize, first: NSRect, last: NSRect, atEnd: Bool, across: CGFloat? = nil) -> NSPoint {
        let above = first.maxY + 8, below = last.minY - 8 - s.height
        var y = atEnd ? below : above
        if y + s.height > view.bounds.height - barInset - 4 { y = below } else if y < 4 { y = above }
        let mid = across.map { min(max($0, first.minX), first.maxX) } ?? (atEnd ? last.maxX - min(last.width, 160) / 2 : first.minX + min(first.width, 160) / 2)
        return NSPoint(x: min(max(8, mid - s.width / 2), view.bounds.width - s.width - 8), y: y)
    }

    @discardableResult func markSelection(_ type: PDFAnnotationSubtype, tone: Tone? = nil, note: Bool = false) -> Bool {
        guard canMark else { NSSound.beep(); say(String(localized: "No marks on a build: the next build writes it again", comment: "A LaTeX build's PDF is rewritten at each build, so it takes no highlights")); return false }
        guard let sel = pdf.currentSelection, !(sel.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { NSSound.beep(); return false }
        let t = tone ?? Tone.last
        Tone.last = t
        let made = Marks.make(sel, type, t)
        guard !made.isEmpty else { NSSound.beep(); return false }
        add(made, name: type == .underline ? String(localized: "Underline", comment: "Mark kind") : String(localized: "Highlight", comment: "Mark kind"))
        pdf.clearSelection(); updateBar()
        if note, let (a, p) = made.last { openNote(a, on: p) }
        return true
    }
    func add(_ marks: [(PDFAnnotation, PDFPage)], name: String) {
        marks.forEach { $0.1.addAnnotation($0.0) }
        undoable(name) { $0.remove(marks, name: name) }
        marksChanged()
    }
    func remove(_ marks: [(PDFAnnotation, PDFPage)], name: String) {
        marks.forEach { $0.1.removeAnnotation($0.0) }
        undoable(name) { $0.add(marks, name: name) }
        marksChanged()
    }
    func setTone(_ a: PDFAnnotation, on page: PDFPage, to t: Tone) {
        Tone.last = t
        recolor(a, Marks.filled(a) ? t.color : t.pen)
    }
    /// a colour Preview or Zotero gave it comes back as it was on undo
    func recolor(_ a: PDFAnnotation, _ c: NSColor) {
        let text = a.type == "FreeText", was = text ? a.fontColor ?? .black : a.color   // a text's colour is its words'
        if text { a.fontColor = c } else { a.color = c }
        a.modificationDate = Date()
        undoable(String(localized: "Change Colour", comment: "Undo action name")) { $0.recolor(a, was) }
        marksChanged()
    }
    /// AppKit groups by event; a change made with no group open (from a timer, say) gets a group of its own here rather
    /// than one left open until the next event
    func undoable(_ name: String, _ undo: @escaping (Reader) -> Void) {
        guard let u = undoManager else { return }
        let own = u.groupingLevel == 0
        if own { u.beginUndoGrouping() }
        u.registerUndo(withTarget: self, handler: undo)
        u.setActionName(name)
        if own { u.endUndoGrouping() }
    }
    /// the mark kept and picked with its bar
    func deleteNote(of a: PDFAnnotation, on page: PDFPage) {
        let was = a.contents
        closeNote()
        a.contents = nil; a.modificationDate = Date()
        undoable(String(localized: "Delete Note", comment: "Tooltip and undo name: a mark's note taken away, the mark kept")) { r in
            a.contents = was; r.marksChanged(); r.undoable(String(localized: "Delete Note", comment: "Tooltip and undo name: a mark's note taken away, the mark kept")) { $0.deleteNote(of: a, on: page) }
        }
        marksChanged()
        pick(a, on: page)
    }
    /// the file written a moment after the typing stops
    func setNote(_ a: PDFAnnotation, on page: PDFPage, to text: String) {
        // no note at all when it has no words: blank, PDFKit (macOS 27) still puts its bubble on a highlight (Marks.hasNote)
        a.contents = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text; a.modificationDate = Date()
        if a.type == "FreeText" { Drawn.fit(a) }   // the words on the page, its box grown with them
        marksChanged()
    }
    func openNote(_ a: PDFAnnotation, on page: PDFPage) {
        closeNote()
        let editor = MarkNoteEditor(mark: a, page: page, reader: self)
        let pop = NSPopover(); pop.contentViewController = editor; pop.contentSize = NSSize(width: 300, height: 150)
        // closed by Proof, not by itself: a transient popover takes the press that closes it, so its own mark could not
        // be dragged (Selected.swift, watchNote)
        pop.behavior = .applicationDefined
        pop.delegate = self
        watchNote(pop)
        // under the mark's last line, the text above it left in view (the bottom edge is maxY in a flipped view)
        pop.show(relativeTo: noteAnchor(a, on: page), of: pdf, preferredEdge: pdf.isFlipped ? .maxY : .minY)
        notePopover = pop; noteShownAt = pdf.scroller?.contentView.bounds.origin
        if sidebarOpen(), contents.mode == .marks { contents.marks.choose(a) }
    }
    /// in the page view's points
    func noteAnchor(_ a: PDFAnnotation, on page: PDFPage) -> NSRect { pdf.convert(Marks.lines(a).last ?? a.bounds, from: page) }
    func closeNote() { let p = notePopover; notePopover = nil; p?.close(); signs.refresh() }   // gone before it closes: its mark is put down (Tools.swift, noteClosed)
    /// The popover is anchored in the page view, which stays still as its pages scroll: a scroll or a zoom of any kind
    /// would leave it pointing at where the mark was
    func noteMoved(to now: NSPoint?) {
        guard notePopover != nil, let was = noteShownAt, let now, abs(now.x - was.x) > 0.5 || abs(now.y - was.y) > 0.5 else { return }
        closeNote()
    }
    /// a link under the click is the link's
    func clicked(at p: NSPoint) {
        guard (pdf.currentSelection?.string ?? "").isEmpty else { unpick(); return }   // text selected from a picked highlight: its bar the selection's
        guard let page = pdf.page(for: p, nearest: false) else { return }
        let at = pdf.convert(p, to: page)
        if page.annotation(at: at)?.type == "Link" { return }
        if let a = Marks.at(at, on: page) { present(a, on: page) }   // its bar, or its popover when it has a note
    }

    func marksChanged() {
        // what is picked, open or typed follows the document: a mark taken away by any change (an undo, a redo, a
        // delete) is put down with it, its bar, its popover or its editor with it
        func gone(_ a: PDFAnnotation, _ p: PDFPage) -> Bool { !p.annotations.contains { $0 === a } }
        if let t = typing, gone(t.mark, t.page) { typing = nil; t.frame.removeFromSuperview(); t.mark.shouldDisplay = true; view.window?.makeFirstResponder(pdf) }   // shown, for a redo to bring it back
        if let (a, p) = noteMark, gone(a, p) { closeNote() }
        if let (a, p) = pickedMark, gone(a, p) { unpick() }
        if noteHover.isShown { hoverNote(window: hoverAt) }   // its mark's note taken away, or the mark: asked again
        contents.marks.reload(pdf.document); contents.showEmpty()
        signs.refresh()
        marksDirty = true
        scheduleSave()
    }
    func scheduleSave() {
        saving?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saving = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }
    /// coordinated, as iCloud may hold it; its new stamp taken so the watch does not read it back
    @discardableResult func saveNow() -> Bool {
        saving?.cancel(); saving = nil
        guard marksDirty, let doc = pdf.document else { return false }
        // a passage lit for a moment (\lv's line, a chat's citation) is never written: taken off while the file is made
        let lit = (0..<doc.pageCount).compactMap { doc.page(at: $0) }.flatMap { p in p.annotations.filter { $0.userName == Marks.flash }.map { (p, $0) } }
        lit.forEach { $0.0.removeAnnotation($0.1) }
        // the text being typed written as it will be when the typing ends: shown, though hidden meanwhile under its
        // editor, or left out while it has no words
        let typed = typing.map { ($0.page, $0.mark) }
        let blank = typed.flatMap { (p, t) in (t.contents ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? (p, t) : nil }
        typed?.1.shouldDisplay = true
        if let (p, t) = blank { p.removeAnnotation(t) }
        let made = doc.dataRepresentation()
        if let (p, t) = blank { p.addAnnotation(t) }
        typed?.1.shouldDisplay = false
        lit.forEach { $0.0.addAnnotation($0.1) }
        guard let data = made else { return false }
        var ok = false, error: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: [.forReplacing], error: &error) { u in ok = (try? data.write(to: u, options: .atomic)) != nil }
        if ok { stamp = stampNow; marksDirty = false; saves += 1 } else { say(String(localized: "The marks could not be saved")) }
        return ok
    }
}
