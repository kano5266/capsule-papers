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
    /// hosted with no card header over the page: its search the right column's top
    var headerless = false
    /// headerless, the window's room above the pages and right of them (ReaderPanel.hostRoom)
    @Published var roomTop: CGFloat = 0
    @Published var roomRight: CGFloat = 0
    @Published var fullScreen = false   // the window's buttons then come down with the menu bar, on a pill (FullScreenForm), no room kept for them
    @Published var pane: Pane = .first
    /// Settings' trial of panes: the lists views of a right area (PaneStack) in place of the column
    @Published var panes = UserDefaults.standard.bool(forKey: ProofPanes.key)
    /// a search on: the list Pages shows, if one was chosen during it (else its results)
    @Published var pagesInSearch: Pane?
    func pagesPane(_ shows: Int) -> Pane { searching ? pagesInSearch ?? .results : Pane(rawValue: shows) ?? .pages }
    @Published var paneWidth: CGFloat = UserDefaults.standard.object(forKey: "paneWidth") as? CGFloat ?? Frame.paneStandard {
        didSet { UserDefaults.standard.set(Double(paneWidth), forKey: "paneWidth") }
    }
    @Published var buttons = Buttons()
    /// the page's search, open while a search is on (PageSearch)
    let searchFold: SearchFold = MainActor.assumeIsolated { let f = SearchFold(); f.motion = SidebarModel.glassMotion; return f }
    var searching: Bool {
        get { MainActor.assumeIsolated { searchFold.open } }
        set { MainActor.assumeIsolated { searchFold.open = newValue } }
    }
    @Published var query = ""
    /// dragged at its edge, as Notes' list
    @Published var columnWidth: CGFloat = UserDefaults.standard.object(forKey: "columnWidth") as? CGFloat ?? Frame.sidebar {
        didSet { UserDefaults.standard.set(Double(columnWidth), forKey: "columnWidth") }
    }
    @Published var windowWidth: CGFloat = 900
    var widestColumn: CGFloat { ColumnEdge.widest(windowWidth - 2 * Frame.inset - 400) }
    var column: CGFloat { ColumnEdge.fitted(columnWidth, widest: widestColumn) }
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
    var choose: (Pane) -> Void = { _ in }
    var toggle: () -> Void = {}
    var zoom: (Bool) -> Void = { _ in }
    /// the search (ProofFind.swift)
    @Published var foundAt = 0
    @Published var foundCount = 0
    @Published var seeking = false   // the search still finding: the field says nothing yet rather than "No Results"
    var step: (Int) -> Void = { _ in }
    /// searched a moment after the last key
    var typed: (String) -> Void = { _ in }
    var endSearch: () -> Void = {}
}

struct ProofFrame: View {
    @ObservedObject var model: SidebarModel
    let page: NSView
    let lists: NSView
    let contents: Contents
    let room: (CGFloat, CGFloat) -> Void   // the column's room at each step of its slide, for the pages' inset, and its room when out
    let paneRoom: (CGFloat, CGFloat) -> Void   // with panes, the right area's, the same way

    var body: some View {
        ZStack {
            WindowGround().ignoresSafeArea().opacity(model.hosted ? 0 : 1)   // a tab of Papers' on Papers' ground
            BarWash().ignoresSafeArea().opacity(model.washHidden || model.hosted ? 0 : 1)
            /* the diff's ground between its sides' washes, the system's under-page grey (Preview's round its pages),
               never the white or black of a page, which a page lying by it would vanish into: drawn by the diff itself
               round the washes (DiffView.ground) */
            PageSheets(model: model, page: page)   // the whole window
            if model.panes {
                ProofPanes(model: model, contents: contents, room: paneRoom)
            } else {
            ZStack(alignment: .topLeading) {
                /* the column's room (its inset, itself and the gap after it), measured as it moves */
                HStack(spacing: 0) {
                    Color.clear.frame(width: (model.column + 2 * Frame.inset) * model.reveal)
                    RoomProbe(report: { [model] L in room(L, model.column + 2 * Frame.inset) })
                }
                /* over the pages' view, so its material is whole from the first step: faded in with the slide, the page
                   under it stays sharp */
                SideColumn(width: model.column, most: model.widestColumn, parked: model.reveal, material: 1,
                           edgeLive: model.reveal == 1, set: { model.columnWidth = $0 }) { ColumnCard(model: model, lists: lists) }
                    .padding(Frame.inset)
                    .allowsHitTesting(model.reveal > 0.5)
            }
            .coordinateSpace(.named("proofFrame"))
            }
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
    private var room: CGFloat { model.fullScreen ? 0 : 1 - reveal }
    /* with panes the column is never out: the right area's reveal moves nothing on the left */
    private var reveal: CGFloat { model.panes ? 0 : model.reveal }
    /// the header's last button and the right column under it: 3 beyond the page's scroll bar widened under the pointer
    /// (its knob measured 3 to 14 in), as the knob is 3 from the edge
    static let right: CGFloat = 17
    /// in a card of Papers', its card headers' last button's inset (headerLine)
    private var right: CGFloat { model.hosted ? Frame.buttonInset : Self.right }
    private var buttonSize: ButtonSize { model.hosted ? ButtonSize() : ButtonSize.window }

    var body: some View {
        ZStack(alignment: .top) {
            Hosted(view: page)
            /* hosted in Papers, the card's header is Papers' own, one for its library and a paper, holding this page's
               search (PageSearch) */
            if !model.hosted {
                /* the band down from the window's top, else the page under it takes a press there */
                Color.clear.cardHeader(height: top + Frame.header)
                HeaderRow(spacing: 8, end: 8) {
                    if !model.panes && model.reveal < 0.5 {
                        CardButton(symbol: "sidebar.left", help: "Show Sidebar (⌥⌘1)") { model.toggle() }
                    }
                    /* the window's tabs from a second PDF, in the title's place; else the PDF's name and folder, as
                       Text's title, none in the diff (its washes say which side is which) */
                    if model.tabs.count > 1 {
                        ProofTabs(model: model)
                    } else if let url = model.pdf, !model.diffOn {
                        ProofTitle(url: url, model: model).offset(y: -model.pageUp)
                    }
                    HStack(spacing: 8) {
                        PageSearch(model: model)
                        if model.panes { ProofPaneButtons(model: model) }
                    }
                    .headerEnd()
                }
                /* a toolbar's line, as Finder's: the window's buttons where macOS puts them and these on their line,
                   their middles 26 below the window's top. The last 17 from the window's edge, clear of the page's
                   scroll bar (Finder's 8 lies over it) */
                /* before the row the window's buttons' room as the pages reach them and the row's 8 after it, both
                   nothing with the column out, so the title stands the row's 8 after the column card, as after the
                   sidebar button with the column in */
                .padding(.leading, edge + (model.column + 2 * Frame.inset - edge) * reveal + (Frame.lightsSpacer + Frame.buttonGap) * room).padding(.trailing, right)
                .frame(height: top + Frame.header)
            }
        }
        /* the right column under the header's last button, one width with it, each group 6 apart as Maps' are: the zoom
           group, fixed, then the tools' rail, growing downward, then a sideways page's turn */
        .overlay(alignment: .topTrailing) {
            VStack(alignment: model.headerless ? .trailing : .center, spacing: 6) {
                if model.headerless { PageSearch(model: model) }
                if model.buttons.zoom { ZoomGroup(model: model) }
                if model.canMark { ToolRail(model: model) } else { BuildTools(model: model) }
                GlassGroup(spacing: 0) {
                    if let t = model.turn { TurnButton(model: model, turn: t).glassTransition(.materialize) }
                }
            }
            /* hosted in Papers, beside its Show Panel: the column a group of its own, the page's inset below the header */
            .padding(.top, model.headerless ? model.roomTop + Frame.inset : model.hosted || model.panes ? top + Frame.header : (top + Frame.header + buttonSize.size) / 2 + 6)
            .padding(.trailing, model.headerless || model.panes ? model.roomRight + right : right)
        }
        /* the page's header and its right column at the window's own level, so the Mac's size (ButtonSize.window); the
           column's card keeps the card's, and so does all of it in a tab of Papers', a card there */
        .environment(\.buttonSize, buttonSize)
    }
}

/// a page's search, the frame's FoldingSearch with the count and the steps, in the page's header or, hosted, in Papers'
/// card header; it stays open until Esc or its close (ReaderPanel.endSearch)
struct PageSearch: View {
    @ObservedObject var model: SidebarModel
    var body: some View {
        /* made afresh after each close's morph (GlassDrop.swift, GlassDropContainer): two quick opens and closes,
           clicks 0.15 and 0.3 s apart, leave the closed field's glass over the button, taking its clicks */
        GlassDropContainer(open: model.searching, spacing: 8, settle: 0.4 * MarkBar.slow) {
            FoldingSearch(text: $model.query, fold: model.searchFold, prompt: "Search", keepsButton: model.buttons.search, width: 300,
                          steps: FindSteps(count: model.foundCount, at: model.foundAt, seeking: model.seeking,
                                           previousHelp: "Previous (⇧Return, N)", nextHelp: "Next (Return, n)", step: model.step),
                          folded: model.endSearch)
        }
        .onChange(of: model.query) { _, q in if model.searching { model.typed(q) } }
    }
}

/// a LaTeX build's tools, in the markup tools' place: a build takes no marks
struct BuildTools: View {
    @ObservedObject var model: SidebarModel
    @Environment(\.cardGlass) private var glass
    @Environment(\.onGlass) private var on
    @Environment(\.appearsActive) private var active
    @Environment(\.buttonSize) private var buttonSize
    var body: some View {
        RailPart(help: model.diffOn ? "Hide Diff (⌘D)" : "Show Diff (⌘D)") { model.toggleDiff() } label: {
            Image(systemName: "clock.arrow.circlepath").font(.system(size: buttonSize.symbol ?? 15))
                .foregroundStyle(model.diffOn && active ? AnyShapeStyle(Color.white) : model.canDiff ? AnyShapeStyle(Color.primary) : AnyShapeStyle(.tertiary))
        }
        .disabled(!model.canDiff && !model.diffOn)
        .rimmedGlass(((model.diffOn ? on : glass) ?? .regular).interactive(), in: Capsule())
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
    @Environment(\.buttonSize) private var buttonSize
    var help: LocalizedStringResource { turn.right ? "Turn Page \(turn.page) Right" : "Turn Page \(turn.page) Left" }
    var body: some View {
        RailPart(help: help) { model.turnPage() } label: {
            Image(systemName: turn.right ? "rotate.right" : "rotate.left").font(.system(size: buttonSize.symbol ?? 15))
                .foregroundStyle(turn.upright && active ? AnyShapeStyle(Color.white) : AnyShapeStyle(Color.primary))
        }
        .rimmedGlass(((turn.upright ? on : glass) ?? .regular).interactive(), in: Capsule())
        .animation(.easeInOut(duration: 0.2), value: turn.upright)
    }
}

/// Zoom In over Zoom Out, as Maps keeps its zoom; the zoom itself shows on the page number's badge while it changes
/// (Reader.scaleChanged)
struct ZoomGroup: View {
    @ObservedObject var model: SidebarModel
    @Namespace private var glass
    var body: some View {
        GlassGroup(spacing: 8) {
            VStack(spacing: 0) {
                RailPart(help: "Zoom In (⌘=)") { model.zoom(true) } label: { RailSymbol(name: "plus") }.glassPiece("in", joined: "zoom", in: glass)
                RailPart(help: "Zoom Out (⌘-)") { model.zoom(false) } label: { RailSymbol(name: "minus") }.glassPiece("out", joined: "zoom", in: glass)
            }
        }
        .glassGroupRim()
    }
}

struct ColumnCard: View {
    @ObservedObject var model: SidebarModel
    let lists: NSView
    @State private var lightsLine: CGFloat = 0   // how far the window's buttons' middle lies from the row's (Updates.swift)

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if !model.fullScreen && !model.hosted { Color.clear.frame(width: Frame.lightsSpacer, height: 1) }   // the window's buttons, on this card while it is out
                Spacer(minLength: 8)
                CardButton(symbol: "sidebar.left", help: "Hide Sidebar (⌥⌘1)") { model.toggle() }
            }
            .headerLine(.title)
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
                (Pane.pages, "rectangle.portrait.on.rectangle.portrait", String(localized: "Thumbnails (⌥⌘2)")),
                (Pane.contents, "list.bullet.indent", String(localized: "Table of Contents (⌥⌘3)")),
                (Pane.marks, "highlighter", String(localized: "Highlights and Notes (⌥⌘4)"))]
                + (model.canMark && proofChatOn ? [(Pane.chat, Frame.chatSymbol, String(localized: "Chat (⌥⌘5)"))] : [])   /* none on a build; Slides' conversation card's symbol, the agent's chat one look in every app */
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

/// An AppKit view in SwiftUI, in a holder of its own: another view handed in its place replaces it there as a cut.
/// Given a SwiftUI identity of its own instead, each view made SwiftUI build its host anew at every tab switch: 55 ms a
/// switch against 45 with the holder.
struct Hosted: NSViewRepresentable {
    let view: NSView
    func makeNSView(context: Context) -> Holder { let h = Holder(); h.hold(view); return h }
    func updateNSView(_ h: Holder, context: Context) { h.hold(view) }
    final class Holder: NSView {
        func hold(_ v: NSView) {
            guard subviews.first !== v else { return }
            subviews.first?.removeFromSuperview()
            v.frame = bounds
            v.autoresizingMask = [.width, .height]
            addSubview(v)
        }
    }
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


/* ---------- the reader's lists as views of a right area (panes): Proof's window and a tab of Papers' alike ---------- */

enum ReaderPanes {
    static var pages: PaneItem {
        PaneItem(id: "pages", symbol: "rectangle.portrait.on.rectangle.portrait",
                 name: String(localized: "panes.pages", defaultValue: "Pages", comment: "a view of a PDF's thumbnails or its table of contents"))
    }
    static var marks: PaneItem { PaneItem(id: "highlights", symbol: "highlighter", name: String(localized: "Highlights", comment: "a PDF's highlights and notes")) }
    /// Pages' list when no search is on: Thumbnails or Contents
    static let pagesKey = "panePagesShows"
}

/// Pages' switch, in its card's header: Thumbnails or Contents, and the results while a search is on
struct PagesSwitch: View {
    @ObservedObject var model: SidebarModel
    @AppStorage(ReaderPanes.pagesKey) private var shows = Pane.pages.rawValue
    var body: some View {
        GlassSwitch(chosen: Binding(get: { model.pagesPane(shows) }, set: { if model.searching { model.pagesInSearch = $0 } else { shows = $0.rawValue } }), choices: [
            (Pane.pages, "rectangle.portrait.on.rectangle.portrait", String(localized: "Thumbnails")),
            (Pane.contents, "list.bullet.indent", String(localized: "Table of Contents"))]
            + (model.searching ? [(Pane.results, "magnifyingglass", String(localized: "Search Results"))] : []), symbols: true).fixedSize()
    }
}

/// a list of the reader's as a view: Pages' chosen one, or the highlights
struct ListPane: View {
    @ObservedObject var model: SidebarModel
    let contents: Contents
    let marks: Bool
    @AppStorage(ReaderPanes.pagesKey) private var shows = Pane.pages.rawValue
    var body: some View { Hosted(view: contents.apart(marks ? .marks : model.pagesPane(shows))) }
}

/// Proof's right area with panes: the lists' cards, slid in from the right as the column was from the left, the pages
/// told the room it takes at each step
struct ProofPanes: View {
    static let key = "paneLayout"
    static let viewsKey = "paneViews", sharesKey = "paneShares", defaults = "pages"
    @ObservedObject var model: SidebarModel
    let contents: Contents
    let room: (CGFloat, CGFloat) -> Void
    @AppStorage(ProofPanes.viewsKey) private var views = ProofPanes.defaults
    @AppStorage(ProofPanes.sharesKey) private var shares = ""
    @State private var choosing = false
    static var chatItem: PaneItem { PaneItem(id: "chat", symbol: Frame.chatSymbol, name: String(localized: "Chat")) }
    /// the views offered: the Chat in a private build, while it is on and the PDF takes marks
    static func store(_ model: SidebarModel) -> PaneStore {
        let items = [ReaderPanes.pages, ReaderPanes.marks], chatShown = false
        return PaneStore(columnsKey: viewsKey, sharesKey: sharesKey, defaults: defaults, items: items, hidden: chatShown ? [] : ["chat"])
    }
    var body: some View {
        let store = ProofPanes.store(model)
        let n = CGFloat(PaneDrag.shared.preview.map { max(1, $0.count) } ?? store.columnCount(views)), gaps = Frame.inset * (n - 1)
        let most = max(Frame.paneLeast, model.windowWidth - 2 * Frame.inset - 400)
        let shared = model.windowWidth - 2 * Frame.inset, count = Int(n)
        let c = max(PaneShare.column(max(model.paneWidth, Frame.paneLeast), n: count, room: shared), Frame.paneLeast)
        let w = min(c * n + gaps, most), full = w + 2 * Frame.inset
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            /* the area's room, its inset and the gap before it, measured as it moves */
            Color.clear.frame(width: full * model.reveal)
                .background(RoomProbe { [model] x in room(model.windowWidth - x, full) })
        }
        .overlay(alignment: .topTrailing) {
            PaneStack(store: store, arrangement: views, shares: shares, togglePanel: { model.toggle() }) { v in
                switch v.id {
                case ReaderPanes.pages.id: ListPane(model: model, contents: contents, marks: false)
                case ReaderPanes.marks.id: ListPane(model: model, contents: contents, marks: true)
                default:
                    EmptyView()
                }
            } buttons: { v, top in
                if v.id == ReaderPanes.pages.id { PagesSwitch(model: model) }
                if top {
                    PaneViewsButton(open: $choosing) {
                        PaneMenu(store: store, items: store.items.filter { !store.hidden.contains($0.id) }, lit: Set(store.columns(views).joined()),
                                 choose: { v in store.choose(v, panel: true) { model.toggle() } }, done: { choosing = false })
                    }
                }
            }
            .frame(width: w)
            .animation(Frame.slide, value: n)
            .overlay(alignment: .leading) {
                ColumnEdge(side: .leading, width: w, least: Frame.paneLeast * n + gaps, most: most,
                           standard: max(PaneShare.column(Frame.paneStandard, n: count, room: shared), Frame.paneLeast) * n + gaps,
                           set: { model.paneWidth = PaneShare.one(for: ($0 - gaps) / n, n: count, room: shared) })
            }
            .padding(.top, Frame.inset + Frame.header).padding([.trailing, .bottom], Frame.inset)
            .offset(x: (1 - model.reveal) * full)
            .opacity(model.reveal)
            .allowsHitTesting(model.reveal > 0.5)
        }
        .onChange(of: model.searching) { _, on in
            if on { store.add(ReaderPanes.pages); if model.reveal < 0.5 { model.toggle() } }
        }
    }
}

/// the panel's button and the views button, one capsule at the header's end; the views button grows into their card
struct ProofPaneButtons: View {
    @ObservedObject var model: SidebarModel
    var body: some View {
        let shown = model.reveal > 0.5
        CardButton(symbol: "sidebar.right", help: shown ? "Hide Sidebar (⌥⌘1)" : "Show Sidebar (⌥⌘1)") { model.toggle() }
    }
}
