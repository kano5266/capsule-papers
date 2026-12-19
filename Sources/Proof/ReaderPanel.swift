import AppKit
import PDFKit
import SwiftUI

/// Held by Proof's window (ReaderWindow, its subclass) or by a tab of Capsule Papers' (hosted).
class ReaderPanel: NSObject {
    let reader: Reader
    var url: URL { reader.url }
    let holder = NSViewController()
    let model = SidebarModel()
    private(set) var page: PageHost!
    private(set) var lists: NSView!
    private var swiping: Any?
    /// told each time the column has opened or closed
    var onSidebar: ((Bool) -> Void)?
    var sidebarShown = false {
        didSet {
            guard sidebarShown != oldValue else { return }
            defer { onSidebar?(sidebarShown) }
            let to: CGFloat = sidebarShown ? 1 : 0
            if model.reveal != to {
                withAnimation(Frame.slide) { model.reveal = to }
            }
            look()
            if sidebarShown { reader.markContents() } else { reader.contentsHidden() }
        }
    }
    /// Proof's window builds the frame itself, once its window is set up and has looked (ReaderWindow.init).
    init(url: URL, hosted: Bool) {
        reader = Reader(url: url)
        reader.ownsUndo = hosted   // Papers' window's undo is the library's: the shown paper's marks undone apart
        super.init()
        model.hosted = hosted
        if hosted { buildFrame(); wire() }
        buttonsWatch = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if !self.model.hosted { self.panesChanged() }
            guard self.model.buttons != ReaderPanel.asked else { return }
            self.look()
        }
    }
    private var buttonsWatch: NSObjectProtocol?
    deinit { if let w = buttonsWatch { NotificationCenter.default.removeObserver(w) } }

    func buildFrame() {
        holder.addChild(reader)
        lists = reader.contents.view
        page = PageHost(page: reader.view)
        page.setInset = { [weak self] l, r in self?.reader.setInsets(left: l, right: r) }
        reader.onCard = true
        // cleared once their view is loaded, as loading sets their style
        for list in [reader.contents.list, reader.contents.pages, reader.contents.marks] as [NSTableView] { list.backgroundColor = .clear }
        // hosted, Papers lays the page and the lists in its own cards
        if model.hosted { holder.view = NSView(); return }
        let host = NSHostingView(rootView: ProofFrame(model: model, page: page, lists: lists, contents: reader.contents,
                                                      room: { [weak page = page] l, full in page?.room(l, full: full) },
                                                      paneRoom: { [weak self] r, full in self?.paneRoom(r, full: full) }))
        host.sizingOptions = []
        host.frame = NSRect(x: 0, y: 0, width: 760, height: 980)
        holder.view = host
    }

    /// Hosted with no header, the page's view the whole window: the room the host's bars and cards take above the pages
    /// and right of them, the pages laid out and centred beside it.
    func hostRoom(top: CGFloat? = nil, right: CGFloat? = nil) {
        let top = top ?? model.roomTop, right = right ?? model.roomRight
        guard abs(top - model.roomTop) > 0.25 || abs(right - model.roomRight) > 0.25 else { return }
        model.roomTop = top; model.roomRight = right
        reader.scrollerBeside = Frame.inset   // against the window's edge or the card's, the inset being the gap before it
        let keep = reader.pdf.readingPlace, was = reader.barInset
        reader.barInset = top
        reader.setInsets(left: 0, right: right)
        reader.noInset()
        if let k = keep, abs(top - was) > 0.5 { reader.keep(k) }
    }

    /// With panes, the right area's room at each step of its slide: the pages beside it, the scroll bar in the gap
    /// before it as against the window's edge.
    func paneRoom(_ r: CGFloat, full: CGFloat) {
        model.roomRight = r
        reader.scrollerBeside = full > 0 ? min(Frame.inset, r * Frame.inset / full) : 0
        reader.setInsets(left: 0, right: r)
    }
    /// The trial of panes switched in Settings: the room the column or the right area took given back.
    private func panesChanged() {
        let on = UserDefaults.standard.bool(forKey: ProofPanes.key)
        guard on != model.panes else { return }
        model.panes = on
        model.roomRight = 0
        reader.scrollerBeside = on ? 0 : nil
        reader.setInsets(left: 0, right: 0)
        sidebarShown = false
    }

    func wire() {
        if !model.hosted { swiping = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in self?.swipe(e) ?? e } }   // Papers' sidebar card takes no swipe
        reader.onPane = { [weak self] p in self?.showPane(p) }
        reader.sidebarOpen = { [weak self] in self?.sidebarShown == true && self?.model.panes == false }
        if model.panes { reader.scrollerBeside = 0 }
        reader.onSearchKey = { [weak self] in self?.askSearch() }
        let pane = Pane.remembered
        reader.contents.show(pane)
        model.pane = pane
        model.choose = { [weak self] p in self?.choosePane(p) }
        model.pdf = reader.url
        reader.onSelection = { [weak self] s in
            guard let self else { return }
            if s == nil, self.reader.area != nil { return }   // an area drawn: what goes with the words, until let go
            if s != nil { self.reader.clearArea() }
            self.model.selected = s.map { ReaderAsk.context($0.0, page: $0.1) }
            /* a scan's lines drawn as a picture once the selection has rested, not at every step of the drag */
            self.picturing?.cancel()
            guard let s, self.reader.scanned else { return }
            let w = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {   // run on the main queue
                    guard let self, let png = self.reader.selectionPicture(), let path = self.model.keepPicture(png) else { return }
                    self.model.selected = ReaderAsk.context(s.0, page: s.1, picture: path)
                }
            }
            self.picturing = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
        }
        model.letGoSelection = { [weak self] in self?.reader.clearArea(); self?.reader.pdf.clearSelection(); self?.model.selected = nil }
        reader.onArea = { [weak self] png, page in
            guard let self, let path = self.model.keepPicture(png) else { return }
            self.model.selected = ReaderAsk.area(page: page, picture: path)
        }
        reader.onAsk = { [weak self] in self?.model.ask() }
        model.undoMarks = { [weak self] marks in if !marks.isEmpty { self?.reader.remove(marks, name: String(localized: "Agent's Marks", comment: "Undo action name: a chat turn's marks taken away")) } }
        model.toggle = { [weak self] in self?.toggleContents() }
        model.toggleDiff = { [weak self] in self?.reader.toggleDiff() }
        model.turnPage = { [weak self] in self?.reader.turnSideways() }
        reader.onTurn = { [weak self] t in
            guard let self, self.model.turn != t else { return }
            // formed and taken away as the selection bar is
            if (self.model.turn == nil) != (t == nil) { withTransaction(Transaction(animation: MarkBar.motion(t != nil))) { self.model.turn = t } } else { self.model.turn = t }
        }
        reader.onWash = { [weak self] on in self?.model.washHidden = !on }
        reader.onPageUp = { [weak self] up in self?.model.pageUp = up }
        reader.onDiffState = { [weak self] in guard let self else { return }; self.model.diffOn = self.reader.diffWanted; self.model.canDiff = self.reader.canDiff }
        model.zoom = { [weak self] bigger in guard let self else { return }; if self.reader.diffShown { self.reader.diff?.zoom(bigger ? 1.25 : 1 / 1.25) } else { self.reader.pdf.zoom(in: bigger) } }
        model.step = { [weak self] by in self?.stepFind(by) }
        model.typed = { [weak self] q in self?.typed(q) }
        reader.onFound = { [weak self] in
            guard let self else { return }
            self.model.foundCount = self.reader.pdf.matches.count; self.model.foundAt = max(0, self.reader.pdf.matchAt); self.model.seeking = self.reader.seeking != nil
        }
        reader.onSearchEsc = { [weak self] in guard let self, self.model.searching else { return false }; self.endSearch(); return true }
        model.endSearch = { [weak self] in self?.endSearch() }
        model.chooseTool = { [weak self] t in self?.reader.setTool(t) }
        reader.onTool = { [weak self] t in if self?.model.tool != t { withAnimation(SidebarModel.glassMotion) { self?.model.tool = t } } }
        reader.onFold = { [weak self] in if self?.model.railOpen == true { self?.model.toggleRail() } }
    }

    /// The window's document for the PDF, if it has a window (ReaderWindow).
    func file(marks: Bool) {}
    func close() {
        if let s = swiping { NSEvent.removeMonitor(s); swiping = nil }
        reader.stop()
    }

   // ---------- the sidebar: the contents or the pages ----------

    func toggleContents() {
        let opening = !sidebarShown
        sidebarShown = opening
        if opening { reader.focusContents() } else { reader.backToPage() }
    }
    /// Chosen again while shown, the sidebar stays, as Preview's.
    private var picturing: DispatchWorkItem?   // a scan's selection drawn as a picture, once it rests
    func choosePane(_ p: Pane) {
        if model.panes { showView(p, toggles: false); return }
        reader.contents.show(p); if p != .results { UserDefaults.standard.set(p.rawValue, forKey: "pane") }
        model.pane = p
        sidebarShown = true
        reader.focusContents()
    }
    func showPane(_ p: Pane) {
        if model.panes { showView(p, toggles: true); return }
        if sidebarShown && reader.contents.mode == p { toggleContents(); return }
        choosePane(p)
    }

    /* with panes, a list's key: its view shown, the panel brought out; again while shown, the view closed. Thumbnails
       and Contents are Pages' two lists */
    private func showView(_ p: Pane, toggles: Bool) {
        let store = ProofPanes.store(model)
        let item: PaneItem
        switch p {
        case .pages, .contents: item = ReaderPanes.pages
        case .marks: item = ReaderPanes.marks
        case .chat: item = ProofPanes.chatItem
        case .results: return
        }
        let lists = p == .pages || p == .contents, was = UserDefaults.standard.integer(forKey: ReaderPanes.pagesKey)
        let showing = sidebarShown && store.shown().contains(item) && (!lists || was == p.rawValue)
        if lists { UserDefaults.standard.set(p.rawValue, forKey: ReaderPanes.pagesKey) }
        if showing { if toggles { MainActor.assumeIsolated { store.close(item) { [weak self] in self?.toggleContents() } } }; return }
        store.add(item)
        if !sidebarShown { toggleContents() }
    }

    private var swipeBegan = false
    private func swipe(_ e: NSEvent) -> NSEvent? {
        guard !model.panes, let w = reader.view.window, e.window === w, e.hasPreciseScrollingDeltas, NSEvent.isSwipeTrackingFromScrollEventsEnabled else { return e }
        if e.phase.contains(.began) {
            let overSidebar = model.reveal > 0.5 && e.locationInWindow.x <= Frame.inset + model.column
            let across = reader.pdf.scroller.map { ($0.documentView?.frame.width ?? 0) > $0.contentView.bounds.width + 1 } ?? false
            swipeBegan = overSidebar || !across
            return e
        }
        guard swipeBegan, e.phase.contains(.changed), abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) else {
            if e.phase.contains(.changed) { swipeBegan = false }
            return e
        }
        swipeBegan = false
        Swipe.follow(e, from: model.reveal.rounded(), least: 0, most: 1) { [weak self] v, t in
            guard let self else { return }
            withTransaction(t) { self.model.reveal = v }
            if v == 0 || v == 1 { self.sidebarShown = v == 1 }
        }
        return nil
    }

   // ---------- the look: no bar, no title, the buttons asked for ----------

    /// Settings' Show zoom controls and Show search, all shown at first, for a stranger to find things.
    static let buttons = ["zoomButtons", "searchButton"]
    static func shows(_ key: String) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    static var asked: SidebarModel.Buttons { .init(zoom: shows("zoomButtons"), search: shows("searchButton")) }

    func look() {
        let b = ReaderPanel.asked
        if model.buttons != b { model.buttons = b }
        let can = reader.canMark
        if !can, model.pane == .chat { choosePane(.first) }
        if model.canMark != can { model.canMark = can; if !can { reader.setTool(nil) } }
        file(marks: can)
        /* the inset only once the page is in its window at its size: Proof's window looks again a turn after it is made */
        guard reader.view.window != nil, let root = reader.pdf.superview else { return }
        root.layoutSubtreeIfNeeded()
        let was = reader.barInset, keep = reader.pdf.readingPlace
        reader.barInset = model.headerless ? model.roomTop : (model.hosted ? 0 : Frame.inset) + Frame.header
        reader.noInset()
        pocketGone()
        if let k = keep, abs(reader.barInset - was) > 0.5 { reader.keep(k) }
    }
    /// The scroll pocket, the band a toolbar gives the scroll view under it: AppKit sets it again as the page scrolls.
    /// In a tab of Capsule Papers' it draws nothing (macOS 26.6 and 27.2).
    private var pocketWatched = false
    func pocketGone() {
    }
   // ---------- search: /, Cmd+F, the header's search ----------

    func askSearch() {
        MainActor.assumeIsolated { model.searchFold.find() }
    }
    private var searching: DispatchWorkItem?, searched = ""
    func typed(_ q: String) {
        searching?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.search(q) }
        searching = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }
    private func search(_ q: String) { searching?.cancel(); searching = nil; searched = q; reader.find(q) }
    func stepFind(_ by: Int) {
        if model.query != searched { search(model.query); return }
        if reader.pdf.matches.isEmpty { if reader.seeking == nil { NSSound.beep() }; return }
        reader.pdf.step(by)
    }
    func endSearch() {
        searching?.cancel(); searching = nil; searched = ""
        withAnimation(SidebarModel.glassMotion) { model.searching = false }; model.query = ""; model.pagesInSearch = nil
        reader.endFind()
        if model.pane == .results { choosePane(.remembered) }
        reader.backToPage()
    }

}
