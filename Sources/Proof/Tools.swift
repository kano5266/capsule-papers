// the marks that do not start from selected text, from a rail down the window's right edge, each a standard PDF
// annotation. The rail folds into one button (⇧⌘A, Preview's key for its Markup toolbar).
import AppKit
import PDFKit
import NaturalLanguage
import SwiftUI
import ProofCore

// ---------- the tools ----------

/// `area` is the Shape tool, its id kept so the commands' ids and the trials stand
enum Tool: String, CaseIterable, Identifiable {
    case note, text, draw, area, symbol
    var id: String { rawValue }
    /// SF Symbols free to use: pencil.tip is kept for PencilKit's drawing and pencil.tip.crop.circle for Apple's Markup
    /// (symbol_restrictions.strings in CoreGlyphs)
    static let railSymbol = "pencil.and.outline"
    /// with symbolWeight, the rail says each tool's setting with no tool chosen
    var symbol: String {
        switch self { case .note: return "note.text"; case .text: return "character.textbox"; case .draw: return "scribble"; case .area: return style.shape.symbol; case .symbol: return style.symbol.symbol }
    }
    var symbolWeight: Font.Weight {
        switch self { case .draw, .area: return ToolStyle.weights[style.width]; default: return .regular }
    }
    var title: LocalizedStringResource {
        switch self {
        case .note: return LocalizedStringResource("Sticky Note", comment: "Markup tool and annotation kind")
        case .text: return LocalizedStringResource("Text", comment: "Markup tool: text written on the page")
        case .draw: return LocalizedStringResource("Draw", comment: "Markup tool, and the undo name for a drawing made")
        case .area: return LocalizedStringResource("Shape", comment: "Markup tool: a rectangle, an oval, an arrow or a line drawn on the page")
        case .symbol: return LocalizedStringResource("Symbol", comment: "Markup tool: a question mark, an exclamation mark, a check, a cross or a star placed on the page")
        }
    }
    var cursor: NSCursor {
        switch self { case .note: return .pointingHand; case .text: return .iBeam; case .draw, .area, .symbol: return .crosshair }
    }
    /// settings beyond its colour, on a second rail; a text's face is its bar's
    var hasSettings: Bool { self == .draw || self == .area || self == .symbol }
    var tones: [Tone] { self == .draw || self == .text || self == .symbol ? Tone.pens : Tone.allCases }
    /// each tool's own, so a thick pen never thickens the next arrow
    var style: ToolStyle {
        get {
            let d = UserDefaults.standard, k = "tool.\(rawValue)."
            var s = ToolStyle(tone: d.string(forKey: k + "tone").flatMap(Tone.init) ?? Tone.last)
            if !tones.contains(s.tone) { s.tone = .blue }
            if let w = d.object(forKey: k + "width") as? Int, ToolStyle.widths.indices.contains(w) { s.width = w }
            if let sh = d.string(forKey: k + "shape").flatMap(ShapeKind.init) { s.shape = sh }
            s.fill = d.bool(forKey: k + "fill")
            if let f = d.string(forKey: k + "face").flatMap(TextFace.init) { s.face = f }
            if let y = d.string(forKey: k + "symbol").flatMap(SymbolKind.init) { s.symbol = y }
            return s
        }
        nonmutating set {
            let d = UserDefaults.standard, k = "tool.\(rawValue)."
            d.set(newValue.tone.rawValue, forKey: k + "tone"); d.set(newValue.width, forKey: k + "width")
            d.set(newValue.shape.rawValue, forKey: k + "shape"); d.set(newValue.fill, forKey: k + "fill"); d.set(newValue.face.rawValue, forKey: k + "face")
            d.set(newValue.symbol.rawValue, forKey: k + "symbol")
        }
    }
}

// ---------- the line or the box while it is drawn ----------

final class Sketch: NSView {
    private let shape = CAShapeLayer()
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        shape.fillColor = nil; shape.lineCap = .round; shape.lineJoin = .round
        layer?.addSublayer(shape)
    }
    required init?(coder: NSCoder) { fatalError("made in code") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() { super.layout(); shape.frame = bounds }
    func show(_ path: CGPath?, colour: NSColor, width: CGFloat) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        shape.path = path; shape.strokeColor = colour.cgColor; shape.lineWidth = width
        CATransaction.commit()
    }
}

// ---------- the rail ----------

/// Built as Apple's "Applying Liquid Glass to custom views" builds its expanding toolbar: one GlassEffectContainer,
/// each piece its own glassEffect and glassEffectID, joined at rest by glassEffectUnion; a piece added within the
/// container's spacing morphs out of its neighbour (.matchedGeometry), the change made in withAnimation
/// (SidebarModel.toggleRail).
struct ToolRail: View {
    @ObservedObject var model: SidebarModel
    @Namespace private var glass
    @State private var glassAt = 0   // the tool the chosen glass is under; kept, faded, while no tool is chosen
    @Environment(\.buttonSize) private var buttonSize

    var body: some View {
        let m = MarkBar.metrics
        GlassGroup(spacing: 8) {
            VStack(spacing: 0) {
                piece("toggle") {
                    RailPart(help: model.railOpen ? "Hide Markup Tools (⇧⌘A)" : "Show Markup Tools (⇧⌘A)") { model.toggleRail() } label: {
                        RailSymbol(name: model.railOpen ? "chevron.up" : Tool.railSymbol).contentTransition(.symbolEffect(.replace))
                    }
                }
                if model.railOpen {
                    /* the chosen glass one shape moving between the tools, as the selection bar's kind does */
                    piece("tools") {
                        VStack(spacing: 0) {
                            ForEach(Tool.allCases) { t in
                                RailPart(help: t.title, chosen: model.tool == t, drawsChosen: false) { model.chooseTool(model.tool == t ? nil : t) } label: { icon(t) }
                                    .modifier(ChosenGuide(on: model.tool == t))
                            }
                        }
                        /* the chosen tool marked whether its settings' rail is beside it or not */
                        .background(alignment: .top) {
                            ChosenGlass().frame(width: buttonSize.size - 4, height: buttonSize.size - 4).frame(width: buttonSize.size, height: buttonSize.size)
                                .offset(y: CGFloat(glassAt) * buttonSize.size)
                                .opacity(model.tool == nil ? 0 : 1)
                                .animation(.easeOut(duration: 0.15 * MarkBar.slow), value: model.tool == nil)
                                .allowsHitTesting(false)
                        }
                        .onAppear { glassAt = model.tool.flatMap { Tool.allCases.firstIndex(of: $0) } ?? 0 }
                        .onChange(of: model.tool) { was, t in
                            guard let t, let i = Tool.allCases.firstIndex(of: t) else { return }   // to none: it fades where it is
                            if was == nil { var x = Transaction(); x.disablesAnimations = true; withTransaction(x) { glassAt = i } }   // from none: there at once, fading in
                            else { withAnimation(.spring(duration: 0.3 * MarkBar.slow, bounce: 0.2)) { glassAt = i } }   // tool to tool: it slides
                        }
                    }
                    if let tool = model.tool {
                        /* the selection bar's line between its colours and its kinds, turned upright */
                        piece("line") { Divider().frame(width: m.line).frame(width: buttonSize.size).padding(.top, 4).padding(.bottom, 6) }
                        ForEach(tool.tones, id: \.self) { t in
                            piece("tone-" + t.rawValue) {
                                RailPart(help: t.title, height: buttonSize.size - 6) { model.setStyle(tool) { $0.tone = t } } label: { ToneDot(tone: t, chosen: model.style(tool).tone == t, pen: tool != .note) }
                            }
                        }
                    }
                }
            }
            /* the chosen tool's settings, its middle level with the tool's icon; 10 apart, past the container's 8, so
               the two glasses never run together */
            .overlay(alignment: Alignment(horizontal: .leading, vertical: .chosenTool)) {
                if model.railOpen, let tool = model.tool, tool.hasSettings {
                    ToolSettings(model: model, tool: tool)
                        .clipShape(Capsule())   // what comes or goes covered by the glass's edge as it grows or closes, never outside it
                        .rimmedGlass((cardGlass ?? .regular).interactive(), in: Capsule())
                        .environment(\.glassRimmed, true)   // a glass of its own beside the rail
                        .glassID("settings", in: glass)
                        .alignmentGuide(.chosenTool) { $0[VerticalAlignment.center] }
                        .offset(x: -(buttonSize.size + 10))   // an alignment guide on.leading is not honoured here: moved by its width
                }
            }
        }
        .glassGroupRim()
    }
    @Environment(\.cardGlass) private var cardGlass
    private func icon(_ t: Tool) -> some View {
        let s = model.style(t)
        let name = t.symbol
        // a cross-fade, not the system's Replace
        return RailSymbol(name: name, weight: t == .draw || t == .area ? ToolStyle.weights[s.width] : nil).contentTransition(.opacity).animation(.easeOut.speed(1 / MarkBar.slow), value: name + "\(s.width)")
    }
    private func piece<C: View>(_ id: String, @ViewBuilder _ content: () -> C) -> some View {
        content().glassPiece(id, joined: "rail", in: glass)
    }
}

extension View {
    /// the one way Proof's groups of joined glass controls are built, inside a GlassEffectContainer
    func glassPiece(_ id: String, joined group: String, in namespace: Namespace.ID) -> some View {
        modifier(GlassPiece(id: id, group: group, namespace: namespace))
    }
}
private struct GlassPiece: ViewModifier {
    let id: String, group: String, namespace: Namespace.ID
    func body(content: Content) -> some View {
        content.appGlass(in: Capsule(), interactive: true)
            .glassID(id, in: namespace)
            .glassUnion(id: group, namespace: namespace)
    }
}

/// as the selection bar draws its kinds
struct RailSymbol: View {
    let name: String
    var weight: Font.Weight? = nil   // a tool's width shown on its icon
    @Environment(\.buttonSize) private var buttonSize   // the window's 15 regular, as the Mac's toolbars; else the bar's 13 semibold
    var body: some View {
        Image(systemName: name).font(buttonSize.symbol.map { .system(size: $0, weight: weight ?? .regular) } ?? .system(size: MarkBar.metrics.symbol, weight: weight ?? MarkBar.metrics.weight)).foregroundStyle(.primary)
    }
}

/// the chosen tool's middle, which its settings' rail is centred on
extension VerticalAlignment {
    private enum ChosenTool: AlignmentID { static func defaultValue(in d: ViewDimensions) -> CGFloat { d[.top] } }
    static let chosenTool = VerticalAlignment(ChosenTool.self)
}
private struct ChosenGuide: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.alignmentGuide(.chosenTool) { $0[VerticalAlignment.center] } } else { content }
    }
}

struct ToolSettings: View {
    @ObservedObject var model: SidebarModel
    let tool: Tool
    @Environment(\.buttonSize) private var buttonSize
    var body: some View {
        let s = model.style(tool), h = buttonSize.size - 6
        VStack(spacing: 0) {
            if tool == .area {
                ForEach(ShapeKind.allCases) { k in
                    // in the glass's motion, as a tool changes: the fill's two go and come, the rail closing up round them
                    RailPart(help: k.title, chosen: s.shape == k, height: h) { withAnimation(SidebarModel.glassMotion) { model.setStyle(tool) { $0.shape = k } } } label: { RailSymbol(name: k.symbol) }
                }
                line
            }
            if tool == .symbol {
                ForEach(SymbolKind.allCases) { k in
                    RailPart(help: k.title, chosen: s.symbol == k, height: h) { model.setStyle(tool) { $0.symbol = k } } label: { RailSymbol(name: k.symbol) }
                }
            }
            if tool != .symbol { ForEach(ToolStyle.widths.indices, id: \.self) { w in
                RailPart(help: Self.widthTitle[w], chosen: s.width == w, height: h) { model.setStyle(tool) { $0.width = w } } label: {
                    Capsule().fill(Color(nsColor: .labelColor)).frame(width: 16, height: [1, 2, 3.5][w])   // .primary draws grey on the glass
                }
            } }
            if tool == .area, s.shape.fills {
                line
                RailPart(help: LocalizedStringResource("No Fill", comment: "A shape's fill: its outline alone"), chosen: !s.fill, height: h) { model.setStyle(tool) { $0.fill = false } } label: { RailSymbol(name: s.shape.symbol) }
                RailPart(help: LocalizedStringResource("Tinted", comment: "A shape's fill: its colour's tint inside"), chosen: s.fill, height: h) { model.setStyle(tool) { $0.fill = true } } label: {
                    ZStack {
                        Image(systemName: s.shape.symbol + ".fill").font(.system(size: buttonSize.symbol ?? MarkBar.metrics.symbol)).foregroundStyle(Color(nsColor: s.tone.color).opacity(0.6))
                        RailSymbol(name: s.shape.symbol)
                    }
                }
            }
        }
        .padding(.vertical, 3)
    }
    private var line: some View { Divider().frame(width: MarkBar.metrics.line).frame(width: buttonSize.size).padding(.vertical, 5) }
    static let widthTitle: [LocalizedStringResource] = [
        LocalizedStringResource("Thin", comment: "A line's width"), LocalizedStringResource("Medium", comment: "A line's width"), LocalizedStringResource("Thick", comment: "A line's width"),
    ]
}

/// a plain button drawing its own state as the bar's parts do (BarFill)
struct RailPart<Label: View>: View {
    let help: LocalizedStringResource
    var chosen = false
    var height: CGFloat? = nil   // nil, the place's button size (ButtonSize)
    var drawsChosen = true   // false where one chosen ground moves behind the parts (the tools)
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var over = false
    @Environment(\.buttonSize) private var buttonSize
    var body: some View {
        Button(action: action) { label().frame(width: buttonSize.size, height: height ?? buttonSize.size).contentShape(Rectangle()) }
            .buttonStyle(BarFill(over: over, chosen: chosen && drawsChosen))
            .onHover { over = $0 }
            .help(Text(help))
            .accessibilityLabel(String(localized: help).replacingOccurrences(of: #"\s*\(.*\)$"#, with: "", options: .regularExpression))
            .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

// ---------- the reader's tools ----------

extension Reader {
    /// none on a build, as it takes no marks
    func setTool(_ t: Tool?) {
        let t = canMark ? t : nil
        pdf.tool = t
        if t != nil { pdf.clearSelection(); updateBar(); unpick() }
        pickLater?.cancel(); pickLater = nil; inkGroup = nil
        (t?.cursor ?? .arrow).set()
        onTool?(t)
    }
    func toolDown(_ e: NSEvent) {
        unpick()   // the picked one put down (the pen's press never reaches picking)
        let p = pdf.convert(e.locationInWindow, from: nil)
        guard let tool = pdf.tool, let page = pdf.page(for: p, nearest: true) else { return }
        let at = pdf.convert(p, to: page), tone = tool.style.tone
        switch tool {
        case .note: let n = Drawn.note(at: at, tone); place(n, on: page, open: false); openPicked(n, on: page)   // its popover, to write in
        case .text: let t = Drawn.text(at: at, tone, face: tool.style.face); place(t, on: page, open: false); typeText(t, on: page)   // typed on the page
        case .draw, .area: follow(e, tool, from: at, on: page)
        case .symbol: let y = Drawn.symbol(tool.style.symbol, at: at, tone.pen); place(y, on: page, open: false); pick(y, on: page)   // its bar at once, as a shape's
        }
    }
    var toolTone: Tone { pdf.tool?.style.tone ?? Tone.last }

    private func follow(_ e: NSEvent, _ tool: Tool, from start: CGPoint, on page: PDFPage) {
        var pts = [start]
        let style = tool.style, width = style.line * pdf.scaleFactor
        func onSketch(_ q: CGPoint) -> CGPoint { sketch.convert(pdf.convert(q, from: page), from: pdf) }
        while let ev = pdf.window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let q = pdf.convert(pdf.convert(ev.locationInWindow, from: nil), to: page)
            if tool == .draw { pts.append(q) } else { pts = [start, q] }
            let path: CGPath
            if tool == .draw { let m = CGMutablePath(); m.addLines(between: pts.map(onSketch)); path = m }
            else { path = Drawn.sketch(style.shape, onSketch(start), onSketch(q), width: width) }
            sketch.show(path, colour: style.tone.pen, width: width)
            if ev.type == .leftMouseUp { break }
        }
        sketch.show(nil, colour: .clear, width: 0)
        if tool != .draw {
            guard let made = Drawn.shape(style.shape, start, pts.last ?? start, style) else { return }
            place(made, on: page, open: false); pick(made, on: page)   // its bar at once
            return
        }
        // a drawing is what is written without stopping, as Apryse's and Acrobat's pens join strokes: a stroke begun
        // within the pen's rest of the last one, near it and in its colour and width, is one more path of it, its own
        // undo step
        let made: PDFAnnotation
        if let (g, gp, ended) = inkGroup, gp === page, g.page === page, e.timestamp - ended <= Drawn.rest, pts.count > 1,
           Drawn.near(g, pts), Marks.tone(g) == style.tone, g.border?.lineWidth == style.line {
            let was = Geometry(g)
            Drawn.join(g, pts, width: style.line)
            changed(g, on: page, from: was, name: Drawn.addName(g))
            made = g
        } else {
            guard let ink = Drawn.ink(pts, style.tone, width: style.line) else { return }
            place(ink, on: page, open: false)
            made = ink
        }
        inkGroup = (made, page, ProcessInfo.processInfo.systemUptime)   // the clock events are stamped by
        // the drawing picked only when the pen rests, as a word is written in strokes; the next stroke begun sooner
        // cancels it (Selected.swift, pickDown)
        let later = DispatchWorkItem { [weak self] in self?.pickLater = nil; if made.page === page { self?.pick(made, on: page) } }
        pickLater = later
        DispatchQueue.main.asyncAfter(deadline: .now() + Drawn.rest, execute: later)
    }
    func place(_ a: PDFAnnotation, on page: PDFPage, open: Bool) {
        add([(a, page)], name: Drawn.addName(a))
        if a.type == "Text" { notesMade.insert(ObjectIdentifier(a)) }
        if open { openNote(a, on: page) }
    }
    /// a text left empty, or a sticky note placed in this session and closed empty, taken away; an empty note already
    /// in the file is left as it is, as Acrobat does
    func noteClosed(_ a: PDFAnnotation, on page: PDFPage) {
        // picked to show its popover (a click, Selected.swift): put down with it, unless its popover opened again or
        // the mouse is moving it
        if let (m, _) = pickedMark, m === a, !pickBar.isShown, (notePopover?.contentViewController as? MarkNoteEditor)?.mark !== a, NSEvent.pressedMouseButtons == 0 { unpick() }
        let away = noteMoving === a || (notePopover?.contentViewController as? MarkNoteEditor)?.mark === a   // only out of the way, or open again
        guard a.type == "FreeText" || (notesMade.contains(ObjectIdentifier(a)) && !away), (a.contents ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, a.page === page else { return }
        page.removeAnnotation(a)
        marksChanged()
    }
}
