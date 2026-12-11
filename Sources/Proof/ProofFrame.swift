// Proof's window in the Capsule Mac apps' frame: the pages on the wash with no card of their own, a PDF page being a
// sheet already; their view the whole window, as Preview's, the column's room its left inset (Reader.leftInset), so
// PDFKit fits, centres or zooms the page beside the column and what is wider runs on under it.
import AppKit
import PDFKit
import SwiftUI
import ProofCore

/// `reveal`: 0 the column away, 1 out, between while it slides or follows the fingers
final class SidebarModel: ObservableObject {
    struct Buttons: Equatable { var zoom = true, search = true }
    @Published var reveal: CGFloat = 0
    /// held by a tab of Capsule Papers' (ReaderPanel): no window of its own, and a card's buttons rather than the window's
    var hosted = false
    @Published var fullScreen = false   // the window's buttons then come down with the menu bar, on a pill (FullScreenForm), no room kept for them
    @Published var pane: Pane = .contents
    @Published var buttons = Buttons()
    @Published var searching = false
    @Published var query = ""
    /// dragged at its edge, as Notes' list
    @Published var columnWidth: CGFloat = UserDefaults.standard.object(forKey: "columnWidth") as? CGFloat ?? Frame.sidebar {
        didSet { UserDefaults.standard.set(Double(columnWidth), forKey: "columnWidth") }
    }
    @Published var windowWidth: CGFloat = 900
    var widestColumn: CGFloat { max(Frame.columnLeast, min(Frame.columnMost, windowWidth - 2 * Frame.inset - 400)) }
    var column: CGFloat { min(max(columnWidth, Frame.columnLeast), widestColumn) }
    @Published var railOpen = UserDefaults.standard.bool(forKey: "markupOpen") { didSet { UserDefaults.standard.set(railOpen, forKey: "markupOpen") } }
    @Published var tool: Tool?
    /// kept by the tool and mirrored here for the rail to show
    @Published var styles: [Tool: ToolStyle] = Dictionary(uniqueKeysWithValues: Tool.allCases.map { ($0, $0.style) })
    func style(_ t: Tool) -> ToolStyle { styles[t] ?? t.style }
    func setStyle(_ t: Tool, _ change: (inout ToolStyle) -> Void) { var s = t.style; change(&s); t.style = s; styles[t] = s }
    @Published var canMark = false   // a build takes no marks
    /// the diff open or opening; `canDiff`, a build to compare with
    @Published var diffOn = false
    @Published var canDiff = false
    @Published var washHidden = false   // the diff's sides each on a wash of their own: the window's hidden, the under-page grey between them
    @Published var pageUp: CGFloat = 0   // how far the first page has gone up from its rest: the title goes up with it (Reader.titleMoved)
    var toggleDiff: () -> Void = {}
    /// the page read set sideways (Sideways.swift): its number from 1, the way it turns upright, and whether it is upright
    struct Turn: Equatable { var page: Int; var right: Bool; var upright: Bool }
    @Published var turn: Turn?
    var turnPage: () -> Void = {}
    @Published var pdf: URL?   // the PDF shown: its Chat's context (ProofChat.swift), and the title's
    /// Proof's window's tabs (ReaderWindow): the PDFs open in it, in order, shown in the header in the title's place
    /// from a second one, as Capsule Notes' tabs; none in a tab of Papers'.
    @Published var tabs: [URL] = []
    var showTab: (URL) -> Void = { _ in }
    var closeTab: (URL) -> Void = { _ in }
    var tearOff: ([URL], NSPoint) -> Void = { _, _ in }   // dragged out of the strip and let go where nothing took them
    var takeTabs: ([URL], URL?) -> Void = { _, _ in }   // dropped on this window's strip or title from another window
    @Published var document: NSDocument?   // an ordinary PDF's (PDFFile, Proof.swift): its title opens the system's popover
    @Published var selected: ChatContext?   // what goes with the Chat's next question: the words selected, an area (ReaderAsk.swift)
    @Published var chatKeys = 0   // changed: the Chat's field given the keys (Ask pressed by the mark bar)
    var letGoSelection: () -> Void = {}
    var ask: @MainActor () -> Void = {}   // Ask pressed: the host's Chat opened
    var keepPicture: @MainActor (Data) -> String? = { _ in nil }   // a picture kept where the host keeps them, its path
    var undoMarks: ([(PDFAnnotation, PDFPage)]) -> Void = { _ in }   // a turn's marks taken away (ProofChat.swift, AddedMarks)
    var chooseTool: (Tool?) -> Void = { _ in }
    func toggleRail() { withAnimation(Self.glassMotion) { if railOpen { chooseTool(nil) }; railOpen.toggle() } }
    /// as Capsule Slides' GlassDrop.morph, so glass morphs alike across the apps
    static var glassMotion: Animation { .smooth(duration: 0.25 * MarkBar.slow) }
    var focusSearch: (() -> Void)?
    var choose: (Pane) -> Void = { _ in }
    var toggle: () -> Void = {}
    var zoom: (Bool) -> Void = { _ in }
    /// the search (ProofFind.swift)
    @Published var foundAt = 0
    @Published var foundCount = 0
    @Published var seeking = false   // the search still finding: the field says nothing yet rather than "No Results"
    var step: (Int) -> Void = { _ in }
    var leaveField: () -> Void = {}
    /// searched a moment after the last key
    var typed: (String) -> Void = { _ in }
    var endSearch: () -> Void = {}
    /// by its button, as / and ⌘F open it (ReaderWindow.askSearch)
    var openSearch: () -> Void = {}
}

struct ProofFrame: View {
    @ObservedObject var model: SidebarModel
    let page: NSView
    let lists: NSView
    let room: (CGFloat, CGFloat) -> Void   // the column's room at each step of its slide, for the pages' inset, and its room when out

    var body: some View {
        ZStack {
            WindowGround().ignoresSafeArea().opacity(model.hosted ? 0 : 1)   // a tab of Papers' on Papers' ground
            BarWash().ignoresSafeArea().opacity(model.washHidden || model.hosted ? 0 : 1)
            /* the diff's ground between its sides' washes, the system's under-page grey (Preview's round its pages),
               never the white or black of a page, which a page lying by it would vanish into: drawn by the diff itself
               round the washes (DiffView.ground) */
            PageSheets(model: model, page: page)   // the whole window
            ZStack(alignment: .topLeading) {
                /* the column's room (its inset, itself and the gap after it), measured as it moves */
                HStack(spacing: 0) {
                    Color.clear.frame(width: (model.column + 2 * Frame.inset) * model.reveal)
                    RoomProbe(report: { [model] L in room(L, model.column + 2 * Frame.inset) })
                }
                /* always there, parked past the window's left edge while away, as Notes' list */
                ColumnCard(model: model, lists: lists).frame(width: model.column)
                    .background {   /* always over the pages' view: the system's thinnest material, as Notes' list on its note,
                                       whole from the first step (faded in with the slide, the page under it stays sharp) */
                        RoundedRectangle(cornerRadius: Frame.radius, style: .continuous).fill(.ultraThinMaterial)
                    }
                    .modifier(Card(faint: true))
                    .overlay(alignment: .trailing) {   /* the gap after it: its width dragged, the pages taking the rest */
                        ColumnEdge(side: .trailing, width: model.column, least: Frame.columnLeast, most: model.widestColumn,
                                   standard: Frame.sidebar, set: { model.columnWidth = $0 })
                            .allowsHitTesting(model.reveal == 1)
                    }
                    .offset(x: -(model.column + Frame.inset + 24) * (1 - model.reveal))
                    .padding(Frame.inset)
                    .allowsHitTesting(model.reveal > 0.5)
            }
            .coordinateSpace(.named("proofFrame"))
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { model.windowWidth = $0 }
        .dropLayer()
        .modifier(TintedGlassRoot())
    }
}

struct PageSheets: View {
    @ObservedObject var model: SidebarModel
    let page: NSView
    /* the row's inset at the window's edge: a card header's 18 past the window's 8 beside its buttons, the window's 8
       alone in full screen, where they are not on this line */
    private var edge: CGFloat { model.fullScreen ? Frame.inset : 18 + Frame.inset }
    /// in a card of Papers' (hosted) the card's own top
    private var top: CGFloat { model.hosted ? 0 : Frame.inset }
    /* the window's buttons' room as the pages reach them; none with the column out (the title the row's 8 after its
       card) and none in full screen (the buttons come down with the menu bar, on a pill, FullScreenForm) */
    private var room: CGFloat { model.fullScreen ? 0 : 1 - model.reveal }
    /// the header's last button and the right column under it: 3 beyond the page's scroll bar widened under the pointer
    /// (its knob measured 3 to 14 in), as the knob is 3 from the edge
    static let right: CGFloat = 17
    /// in a card of Papers', its card headers' 12 (ContentHeader), the widened knob's outer 2 under the column
    private var right: CGFloat { model.hosted ? 12 : Self.right }
    private var chrome: Chrome { model.hosted ? Chrome() : Chrome.window }

    var body: some View {
        ZStack(alignment: .top) {
            Hosted(view: page)
            /* hosted in Papers, the card's header is Papers' own, one for its library and a paper, holding this page's
               search (PageSearch) */
            if !model.hosted {
                /* the band down from the window's top, else the page under it takes a press there */
                Color.clear.cardHeader(height: top + Frame.header)
                HeaderRow(spacing: 8, end: 8) {
                    if model.reveal < 0.5 {
                        CardButton(symbol: "sidebar.left", help: "Show Sidebar (⌥⌘1)") { model.toggle() }
                    }
                    /* the window's tabs from a second PDF, in the title's place; else the PDF's name and folder, as
                       Text's title, none in the diff (its washes say which side is which) */
                    if model.tabs.count > 1 {
                        ProofTabs(model: model)
                    } else if let url = model.pdf, !model.diffOn {
                        ProofTitle(url: url, model: model).offset(y: -model.pageUp)
                    }
                    PageSearch(model: model).headerEnd()
                }
                /* a toolbar's line, as Finder's: the window's buttons where macOS puts them and these on their line,
                   their middles 26 below the window's top. The last 17 from the window's edge, clear of the page's
                   scroll bar (Finder's 8 lies over it) */
                /* before the row the window's buttons' room as the pages reach them and the row's 8 after it, both
                   nothing with the column out, so the title stands the row's 8 after the column card, as after the
                   sidebar button with the column in */
                .padding(.leading, edge + (model.column + 2 * Frame.inset - edge) * model.reveal + (Frame.lights - 18 + 8) * room).padding(.trailing, right)
                .frame(height: top + Frame.header)
            }
        }
        /* the right column under the header's last button, one width with it, each group 6 apart as Maps' are: the zoom
           group, fixed, then the tools' rail, growing downward, then a sideways page's turn */
        .overlay(alignment: .topTrailing) {
            VStack(spacing: 6) {
                if model.buttons.zoom { ZoomGroup(model: model) }
                if model.canMark { ToolRail(model: model) } else { BuildTools(model: model) }
                GlassEffectContainer(spacing: 0) {
                    if let t = model.turn { TurnButton(model: model, turn: t).glassEffectTransition(.materialize) }
                }
            }
            /* hosted in Papers, beside its Show Panel: the column a group of its own, the page's inset below the header */
            .padding(.top, model.hosted ? top + Frame.header + Frame.inset : (top + Frame.header + chrome.size) / 2 + 6).padding(.trailing, right)
        }
        /* the page's header and its right column at the window's own level, so the Mac's size (Chrome.window); the
           column's card keeps the card's, and so does all of it in a tab of Papers', a card there */
        .environment(\.chrome, chrome)
    }
}

/// a page's search, its button and its field one glass, in the page's header or, hosted, in Papers' card header
struct PageSearch: View {
    @ObservedObject var model: SidebarModel
    @Namespace private var glass
    /* the search field's keys, held here, where the header stays, and asked for a turn after the search opens, as
       Capsule Slides' Ask asks for its field's: asked in the field's own onAppear, the asking is sometimes dropped, the
       field being made inside the glass's morph, its AppKit view taken out and put back */
    @FocusState private var fieldKeys: Bool
    var body: some View {
        /* the search's button and its field one glass, so opening morphs the button into the field's close and the zoom
           buttons glide aside, in withAnimation on the rail's motion (SidebarModel.glassMotion) */
        /* made afresh after each close's morph (Frame.swift, GlassDropContainer): two quick opens and closes, clicks
           0.15 and 0.3 s apart, leave the closed field's glass over the button, taking its clicks */
        GlassDropContainer(open: model.searching, spacing: 8, settle: 0.4 * MarkBar.slow) {
            HStack(spacing: 0) {
                if model.searching {   /* opened by its button, / or ⌘F; it stays until Esc on the page or its close (ProofFind.swift) */
                    FindField(model: model, focused: $fieldKeys)
                        .onChange(of: model.query) { _, q in model.typed(q) }
                        .glassEffectID("field", in: glass).glassEffectUnion(id: "search", namespace: glass)
                }
                if model.searching || model.buttons.search {
                    /* in Papers, the field's clear while it holds words, as its library's search */
                    let clears = model.hosted && model.searching && !model.query.isEmpty
                    CardButton(symbol: clears ? "xmark.circle.fill" : model.searching ? "xmark" : "magnifyingglass",
                               help: clears ? "Clear the search" : model.searching ? "Done (Esc)" : model.hosted ? "Search (⌘F)" : "Search (/)",
                               tint: clears ? .secondary : nil, small: model.searching, mark: clears) {
                        if clears { model.query = ""; fieldKeys = true } else if model.searching { model.endSearch() } else { model.openSearch() }
                    }
                    .glassEffectID("button", in: glass).glassEffectUnion(id: "search", namespace: glass)
                }
            }
        }
        .onChange(of: model.searching) { _, on in if on { DispatchQueue.main.async { fieldKeys = true } } }
        .onAppear { model.focusSearch = { fieldKeys = true } }
    }
}

/// a LaTeX build's tools, in the markup tools' place: a build takes no marks
struct BuildTools: View {
    @ObservedObject var model: SidebarModel
    @Environment(\.cardGlass) private var glass
    @Environment(\.onGlass) private var on
    @Environment(\.appearsActive) private var active
    @Environment(\.chrome) private var chrome
    var body: some View {
        RailPart(help: model.diffOn ? "Hide Diff (⌘D)" : "Show Diff (⌘D)") { model.toggleDiff() } label: {
            Image(systemName: "clock.arrow.circlepath").font(.system(size: chrome.symbol ?? 15))
                .foregroundStyle(model.diffOn && active ? AnyShapeStyle(Color.white) : model.canDiff ? AnyShapeStyle(Color.primary) : AnyShapeStyle(.tertiary))
        }
        .disabled(!model.canDiff && !model.diffOn)
        .glassEffect(((model.diffOn ? on : glass) ?? .regular).interactive(), in: Capsule())
        .animation(.easeInOut(duration: 0.2), value: model.diffOn)
    }
}

/// a sideways page turned a quarter at a time, the way that sets it upright; lit while it is upright, as the Diff
/// button is while the diff shows
struct TurnButton: View {
    @ObservedObject var model: SidebarModel
    let turn: SidebarModel.Turn
    @Environment(\.cardGlass) private var glass
    @Environment(\.onGlass) private var on
    @Environment(\.appearsActive) private var active
    @Environment(\.chrome) private var chrome
    var help: LocalizedStringResource { turn.right ? "Turn Page \(turn.page) Right" : "Turn Page \(turn.page) Left" }
    var body: some View {
        RailPart(help: help) { model.turnPage() } label: {
            Image(systemName: turn.right ? "rotate.right" : "rotate.left").font(.system(size: chrome.symbol ?? 15))
                .foregroundStyle(turn.upright && active ? AnyShapeStyle(Color.white) : AnyShapeStyle(Color.primary))
        }
        .glassEffect(((turn.upright ? on : glass) ?? .regular).interactive(), in: Capsule())
        .animation(.easeInOut(duration: 0.2), value: turn.upright)
    }
}

/// Zoom In over Zoom Out, as Maps keeps its zoom; the zoom itself shows on the page number's badge while it changes
/// (Reader.scaleChanged)
struct ZoomGroup: View {
    @ObservedObject var model: SidebarModel
    @Namespace private var glass
    var body: some View {
        GlassEffectContainer(spacing: 8) {
            VStack(spacing: 0) {
                RailPart(help: "Zoom In (⌘=)") { model.zoom(true) } label: { RailSymbol(name: "plus") }.glassPiece("in", joined: "zoom", in: glass)
                RailPart(help: "Zoom Out (⌘-)") { model.zoom(false) } label: { RailSymbol(name: "minus") }.glassPiece("out", joined: "zoom", in: glass)
            }
        }
    }
}

struct ColumnCard: View {
    @ObservedObject var model: SidebarModel
    let lists: NSView
    @State private var lightsLine: CGFloat = 0   // how far the window's buttons' middle lies from the row's (Update.swift)

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if !model.fullScreen && !model.hosted { Color.clear.frame(width: Frame.lights - 18, height: 1) }   // the window's buttons, on this card while it is out
                Spacer(minLength: 8)
                CardButton(symbol: "sidebar.left", help: "Hide Sidebar (⌥⌘1)") { model.toggle() }
            }
            .padding(.leading, 18).padding(.trailing, 12)
            .cardHeader()
            ColumnLists(model: model, lists: lists)
        }
    }
}

/// in Proof's column card, or in Papers' sidebar card while a paper is read there
struct ColumnLists: View {
    @ObservedObject var model: SidebarModel
    private var dotted: Set<Pane> { [] }
    let lists: NSView

    var body: some View {
        VStack(spacing: 0) {
            /* Results while a search is on (ProofFind.swift): its matches by page */
            GlassSwitch(chosen: Binding(get: { model.pane }, set: { model.choose($0) }), choices: [
                (Pane.contents, "list.bullet.indent", String(localized: "Table of Contents (⌥⌘3)")),
                (Pane.pages, "rectangle.portrait.on.rectangle.portrait", String(localized: "Thumbnails (⌥⌘2)")),
                (Pane.marks, "highlighter", String(localized: "Highlights and Notes (⌥⌘4)"))]
                + (model.canMark && proofChatOn ? [(Pane.chat, "text.bubble.badge.sparkles", String(localized: "Chat (⌥⌘5)"))] : [])   /* none on a build; Slides' conversation card's symbol, the agent's chat one look in every app */
                + (model.searching ? [(Pane.results, "magnifyingglass", String(localized: "Search Results"))] : []),
                symbols: true, dotted: dotted)
                .padding(.bottom, 8)
            Hosted(view: lists)
        }
    }
}

/// The column's room is the reader's left inset (Reader.setInsets), set at every step of its slide, so PDFKit draws
/// what comes into view as it comes: moved as a picture, what PDFKit had not drawn stays blank until the slide ends.
/// The view keeps its size: for a zoomed page the inset is a move, for a fitted one a fit to the room.
final class PageHost: NSView {
    let page: NSView
    var setInset: (CGFloat, CGFloat) -> Void = { _, _ in }   // the room given to the reader: its insets, left and right

    init(page: NSView) {
        self.page = page
        super.init(frame: NSRect(x: 0, y: 0, width: 760, height: 980))
        page.translatesAutoresizingMaskIntoConstraints = true
        page.autoresizingMask = []
        addSubview(page)
    }
    required init?(coder: NSCoder) { fatalError("made in code") }
    override var isFlipped: Bool { true }
    override func layout() { super.layout(); page.frame = NSRect(origin: .zero, size: bounds.size) }
    /// a tab of Papers' starts its reader then (ReaderTabs.swift)
    var onWindow: (() -> Void)?
    /* the reader animated out after its tab is gone stays under the pointer for most of a second, and SwiftUI's
       allowsHitTesting does not reach an AppKit view: a click then goes to what comes back under it */
    var leaving = false
    override func hitTest(_ point: NSPoint) -> NSView? { leaving ? nil : super.hitTest(point) }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { onWindow?() } }

    /* Taken out of its window while PDFKit follows a press on the page, the page is kept in the window, hidden, until
       that press ends: PDFKit's press never ends once its view has left its window, not even at the release, and the
       app hangs (measured on macOS 27.2, a plain PDFView alike). WebKit holds its AppKit views back the same way while
       they handle a press (its bug 68585). */
    override func viewWillMove(toWindow w: NSWindow?) {
        super.viewWillMove(toWindow: w)
        if w != nil, page.superview !== self { page.removeFromSuperview(); page.isHidden = false; addSubview(page) }
        guard w == nil, let p = ProofView.pressed, p.isDescendant(of: page), let held = window?.contentView else { return }
        page.isHidden = true
        held.addSubview(page)
        ProofView.whenPressEnds { [weak self] in
            guard let self, self.window == nil, self.page.superview !== self else { return }
            self.page.removeFromSuperview(); self.page.isHidden = false; self.addSubview(self.page)
        }
    }

    /// `L`, the column's right edge, the gap after it included, from the window's left; `full`, the room when out. The
    /// frame's inset at the window's right comes with it, so the two sides match.
    func room(_ L: CGFloat, full: CGFloat) { setInset(L, min(Frame.inset, L * Frame.inset / full)) }
}

/// says where it begins across the window as it moves
struct RoomProbe: NSViewRepresentable {
    let report: (CGFloat) -> Void
    final class Probe: NSView {
        var report: (CGFloat) -> Void = { _ in }
        override func layout() { super.layout(); report(convert(NSPoint.zero, to: nil).x) }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> Probe { let p = Probe(); p.report = report; return p }
    func updateNSView(_ p: Probe, context: Context) { p.report = report }
}

struct Hosted: NSViewRepresentable {
    let view: NSView
    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ v: NSView, context: Context) {}
}

/// An ordinary PDF's click opens the system's popover (Name, Tags, Where), as Text's title; a LaTeX build's and a paper
/// of Papers' open nothing, since LaTeX writes the one again at each build and Papers keeps the other by name. ⌘-click
/// or a right-click, the system's path menu.
struct ProofTitle: View {
    let url: URL
    @ObservedObject var model: SidebarModel
    @State private var open = false
    var body: some View {
        FileTitle(name: url.lastPathComponent, folder: FolderName.of(url.deletingLastPathComponent()), url: url,
                  opens: model.document != nil, open: open) { v in
            guard let d = model.document else { return }
            if SystemTitle.show(d, from: v, closed: { withAnimation(.easeOut(duration: 0.15)) { open = false } }) { open = true }
            else { d.move(nil) }   // a macOS without the popover: the system's Move To…
        }
        .help(model.document != nil ? String(localized: "Rename, tag or move the file") : url.path)
        .tabsTarget(count: 0) { ids, _ in model.takeTabs(ids.compactMap { $0 as? URL }, nil) }
    }
}
