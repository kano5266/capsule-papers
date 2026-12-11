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
    private var swiping: Any?, escaping: Any?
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
        reader.keepsRecent = hosted
        super.init()
        model.hosted = hosted
        if hosted { buildFrame(); wire() }
        buttonsWatch = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.model.buttons != ReaderPanel.asked else { return }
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
        let host = NSHostingView(rootView: ProofFrame(model: model, page: page, lists: lists, room: { [weak page = page] l, full in page?.room(l, full: full) }))
        host.sizingOptions = []
        host.frame = NSRect(x: 0, y: 0, width: 760, height: 980)
        holder.view = host
    }

    func wire() {
        if !model.hosted { swiping = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in self?.swipe(e) ?? e } }   // Papers' sidebar card takes no swipe
        // Esc in the search field ends the search, an empty one too (the field's own Esc only empties it)
        escaping = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, let w = self.reader.view.window, e.window === w, e.keyCode == 53, self.model.searching, w.firstResponder is NSText else { return e }
            self.endSearch(); return nil
        }
        reader.onPane = { [weak self] p in self?.showPane(p) }
        reader.sidebarOpen = { [weak self] in self?.sidebarShown == true }
        reader.onSearchKey = { [weak self] in self?.askSearch() }
        let pane = Pane(rawValue: UserDefaults.standard.integer(forKey: "pane")) ?? .contents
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
        model.undoMarks = { [weak self] marks in if !marks.isEmpty { self?.reader.remove(marks, name: String(localized: "Claude's Marks", comment: "Undo action name: a chat turn's marks taken away")) } }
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
        model.leaveField = { [weak self] in self?.reader.backToPage() }
        model.typed = { [weak self] q in self?.typed(q) }
        reader.onFound = { [weak self] in
            guard let self else { return }
            self.model.foundCount = self.reader.pdf.matches.count; self.model.foundAt = max(0, self.reader.pdf.matchAt); self.model.seeking = self.reader.seeking != nil
        }
        reader.onSearchEsc = { [weak self] in guard let self, self.model.searching else { return false }; self.endSearch(); return true }
        model.endSearch = { [weak self] in self?.endSearch() }
        model.openSearch = { [weak self] in self?.askSearch() }
        model.chooseTool = { [weak self] t in self?.reader.setTool(t) }
        reader.onTool = { [weak self] t in if self?.model.tool != t { withAnimation(SidebarModel.glassMotion) { self?.model.tool = t } } }
        reader.onFold = { [weak self] in if self?.model.railOpen == true { self?.model.toggleRail() } }
    }

    /// The window's document for the PDF, if it has a window (ReaderWindow).
    func file(marks: Bool) {}
    func close() {
        if let s = swiping { NSEvent.removeMonitor(s); swiping = nil }
        if let s = escaping { NSEvent.removeMonitor(s); escaping = nil }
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
        reader.contents.show(p); if p != .results { UserDefaults.standard.set(p.rawValue, forKey: "pane") }
        model.pane = p
        sidebarShown = true
        reader.focusContents()
    }
    func showPane(_ p: Pane) {
        if sidebarShown && reader.contents.mode == p { toggleContents(); return }
        choosePane(p)
    }

    private var swipeBegan = false
    private func swipe(_ e: NSEvent) -> NSEvent? {
        guard let w = reader.view.window, e.window === w, e.hasPreciseScrollingDeltas, NSEvent.isSwipeTrackingFromScrollEventsEnabled else { return e }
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
        if !can, model.pane == .chat { choosePane(.contents) }
        if model.canMark != can { model.canMark = can; if !can { reader.setTool(nil) } }
        file(marks: can)
        /* the inset only once the page is in its window at its size: Proof's window looks again a turn after it is made */
        guard reader.view.window != nil, let root = reader.pdf.superview else { return }
        root.layoutSubtreeIfNeeded()
        let was = reader.barInset, keep = reader.pdf.readingPlace
        reader.barInset = (model.hosted ? 0 : Frame.inset) + Frame.header
        reader.noInset()
        pocketGone()
        if let k = keep, abs(reader.barInset - was) > 0.5 { reader.keep(k) }
    }
    /// The scroll pocket, the band a toolbar gives the scroll view under it: AppKit sets it again as the page scrolls.
    private var pocketWatched = false
    func pocketGone() {
        guard let sv = reader.pdf.scroller else { return }
        for v in sv.subviews where String(describing: type(of: v)) == "NSScrollPocket" && v.alphaValue != 0 { v.alphaValue = 0 }
        guard !pocketWatched else { return }
        pocketWatched = true
        sv.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: sv.contentView, queue: .main) { [weak self] _ in self?.pocketGone() }
    }
   // ---------- search: /, Cmd+F, the header's search ----------

    func askSearch() {
        if model.searching { model.focusSearch?() } else { withAnimation(SidebarModel.glassMotion) { model.searching = true } }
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
        withAnimation(SidebarModel.glassMotion) { model.searching = false }; model.query = ""
        reader.endFind()
        if model.pane == .results { choosePane(Pane(rawValue: UserDefaults.standard.integer(forKey: "pane")) ?? .contents) }
        reader.backToPage()
    }

}
