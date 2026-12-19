/* the library window, three cards on a blur of the desktop: the lists, the papers, the paper */
import AppKit
import SwiftUI
import CommonRules
import PapersCore

struct LibraryWindow: View {
  /* set by Welcome as it ends: the cards then come in one after another, once */
  static var arriving = false
  /* the library's window, shown: its scene's id is papers */
  static var shown: NSWindow? {
    NSApp.windows.first { $0.isVisible && ($0.identifier?.rawValue.hasPrefix("papers") == true || $0.title == "Papers") }
  }
  @Environment(Shelf.self) var shelf
  @EnvironmentObject var libraries: Libraries
  @ObservedObject var tabs: ReaderTabs
  @State private var arrived = !LibraryWindow.arriving
  @State private var papersSize = CGSize(width: 600, height: 600)   /* kept while the papers are hidden under a paper read */
  @StateObject private var actions = WindowActions()
  @State private var place: Place = .all
  @State private var pick = Pick()   /* the list the hand chose, in the sidebar before the window takes it */
  @State private var filter: Set<String> = []
  /* the search held apart, so that a letter makes again the field and what reads it, and this window once an answer is in */
  @State private var finding = Finding()
  /* the query the list shown answers */
  private var query: String { finding.shown }
  @StateObject private var fullText = FullText()   /* the query's words in the files' text, by Spotlight */
  /* the papers chosen in the table, held apart so that only what reads them (the table, the card, ChoiceWatch) is made
     again at a click, not this whole window */
  @State private var choice = Choice()
  private var selection: Set<Row.ID> {
    get { choice.selection }
    nonmutating set { choice.selection = newValue }
  }
  /* the paper also when only it and its own files are chosen: Shift-click takes an opened paper's file rows with it */
  private var selected: Row.ID? {
    if selection.count == 1 { return selection.first }
    let papers = Set(selection.map { Row.parts($0).key })
    return papers.count == 1 ? papers.first : nil
  }
  @State private var trashSelected: TrashItem.ID?
  @State private var personChosen: Set<Person.ID> = []
  @State private var page: CardPage = .info
  @State private var order = [KeyPathComparator(\Row.added, order: .reverse)]   /* the window's, so the copies follow it */
  @State private var adding = false
  @State private var addText = ""   /* a DOI, an arXiv id, BibTeX */
  @State private var emptyingTrash = false

  private var inspector: Bool { shelf.panel }   /* the model's, so it animates */
  private var sidebarShown: Bool { shelf.sidebar }
  /* with panes the library's sidebar stays, faded with the table under a paper read */
  private var sideOut: Bool { tabs.current == nil || panes ? sidebarShown : tabs.columnOut }
  /* with panes: the pages kept under the library until it has come down over them, and the library's table hidden once
     it has gone up */
  @State private var pagesKept = false
  @State private var libraryAway = false
  /* the library's cards faded out, set two turns after the tab changes, so that the reader's work for the paper shown
     is done before the fade starts */
  @State private var lifted = false
  /* the pages' room last told, told again to a reader shown on another tab, whose room the geometry did not change */
  @State private var pagesRoom: (top: CGFloat, right: CGFloat)?
  /* the fade's animation held to the opacity: a transaction's animation (withAnimation) also animated the window's size
     when TitleStrip's accessory changed in the same turn, and the window grew or shrank by the accessory's height at
     each layout pass (macOS 27.2) */
  private var fade: Animation { tabs.switchMotion.smooth ? .smooth(duration: tabs.switchMotion.seconds) : .easeOut(duration: tabs.switchMotion.seconds) }
  @State private var fullScreen = false
  @State private var lightsLine: CGFloat = 0   /* how far the window's buttons' middle lies from the sidebar's top row (Updates.swift) */
  @AppStorage("panelWidth") private var panelWidth: Double = Frame.panel
  @AppStorage(PaneViews.paperKey) private var paneViewsPaper = PaneViews.paperDefault
  @AppStorage(PaneViews.libraryKey) private var paneViewsLibrary = PaneViews.libraryDefault
  /* the right area's columns of views, each panelWidth wide */
  private var paneColumns: Int {
    guard panes else { return 1 }
    if let p = PaneDrag.shared.preview { return max(1, p.count) }
    let paper = tabs.current != nil
    return PaneViews.store(paper: paper).columnCount(paper ? paneViewsPaper : paneViewsLibrary)
  }
  @AppStorage("sidebarWidth") private var sidebarWidth: Double = Frame.sidebar
  @AppStorage("colour") private var colour = AppColour.blue.rawValue
  @AppStorage(ReaderTabs.layoutKey) private var tabLayout = "compact"
  private var compact: Bool { tabLayout == "compact" }
  @AppStorage(ReaderTabs.panesKey) private var paneLayout = false
  private var panes: Bool { paneLayout && !compact }
  private var strip: Bool { !compact && !tabs.tabs.isEmpty }
  @AppStorage("searchButton") private var searchKept = true   /* Settings' Show search */
  private var tabsInHeader: Bool { compact && !tabs.tabs.isEmpty }
  /* the search a round button beside the tabs, growing into the field, as a paper's does */
  private var searchFolds: Bool { tabsInHeader || !searchKept || cramped }
  private var searchShown: Bool { !searchFolds || searchFold.open || !query.isEmpty }
  private let searchWidth: CGFloat = 240
  /* folded too while the list's title and count would not show whole beside the field open */
  @State private var cramped = false
  @State private var titleWidth: CGFloat = 0   /* the title and count at their own width */
  @State private var titleRoom: CGFloat = 0   /* their place up to the header's buttons */
  private func fitSearch() {
    guard searchKept && !tabsInHeader else { return }
    let room = titleRoom - (cramped && !searchShown ? searchWidth - Frame.button : 0)
    let c = room < titleWidth + 10 + 8   /* the HStack's spacing, and 8 kept beside the count */
    if c != cramped { cramped = c }
  }
  @State private var searchFold: SearchFold = { let f = SearchFold(); f.motion = SidebarModel.glassMotion; return f }()
  /* the window's top strip: the tabs' row in Separate, and the cards' headers */
  private var top: CGFloat { Frame.inset + (!strip ? 0 : ReaderStrip.tall + 2 * ReaderStrip.gap - Frame.inset) + Frame.header }

  /* Papers' own layout, not the system's split view, so the cards slide under their own animation and nothing in a
     toolbar is left to jump */
  var body: some View {
    ZStack {
      /* in a window on the cards' header's line, or the tabs' strip's while it shows; in full screen where macOS puts them */
      WindowGround(bar: .pill, lowersButtons: !strip ? Frame.lightsDrop : ReaderStrip.gap + ReaderStrip.tall / 2 - Frame.systemLights, fullScreen: $fullScreen)
        .ignoresSafeArea()
      BarWash().ignoresSafeArea()
      /* a paper's pages on the whole wash, under the tab row and the right card, as Proof's */
      if panes && pagesKept { readerPage().ignoresSafeArea().animation(fade) { $0.opacity(lifted ? 1 : 0) } }
      /* the window's top strip the title bar's wherever nothing over it takes the press (Header.swift, TitleBand) */
      TitleBand()
        .frame(height: top)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
      TitleStrip(height: fullScreen ? 0 : top).frame(width: 0, height: 0)
      GeometryReader { geo in
        let room = geo.size.width - Frame.inset * (sideOut ? 4 : 3) - Frame.papers
        let widestSide = ColumnEdge.widest(room - (inspector ? cardLeast : 0))
        let side = ColumnEdge.fitted(sidebarWidth, widest: widestSide)
        let most = max(cardLeast, room - (sideOut ? side : 0))
        VStack(spacing: 0) {
          /* always there, so neither the strip nor its room is taken out mid-motion: a view taken out is frozen, and
             the strip going up stopped where the room's removal caught it */
          HStack(spacing: 0) {
            if !fullScreen { Color.clear.frame(width: 78, height: 1) }   /* the window's buttons' room, as on the papers' header */
            if !compact { ReaderStrip(tabs: tabs) }
            Spacer(minLength: Frame.inset)
            if panes {
              let shown = shelf.panel
              CardButton(symbol: "sidebar.right", help: shown ? "Hide the panel (⌥⌘I)" : "Show the panel (⌥⌘I)",
                         name: shown ? "Hide Panel" : "Show Panel") { shelf.togglePanel() }
                .environment(\.buttonSize, ButtonSize(size: ReaderStrip.tall, symbol: 17))   /* not on a card: as tall as the tabs' strip */
                .padding(.trailing, Frame.buttonInset)   /* on the right card's buttons' line and the page's column's */
            }
          }
          .frame(height: ReaderStrip.tall)
          /* the strip's glass is drawn apart from what lies on it, and without this came ahead of the tabs */
          .geometryGroup()
          .offset(y: tabs.stripIn ? 0 : -(ReaderStrip.gap + ReaderStrip.tall + 1))
          .allowsHitTesting(tabs.stripIn).accessibilityHidden(!tabs.stripIn)
          /* macOS puts the window's buttons 26 down in this window */
          .padding(.top, ReaderStrip.gap - Frame.inset)
          .frame(height: !strip ? 0 : ReaderStrip.tall + 2 * ReaderStrip.gap - Frame.inset, alignment: .top)
          cards(most: most, side: side, widestSide: widestSide, width: geo.size.width)
            .onChange(of: panes && tabs.current != nil, initial: true) { _, paper in
              if paper { pagesKept = true } else { libraryAway = false }
              let m = tabs.switchMotion
              DispatchQueue.main.async { DispatchQueue.main.async {
                guard (panes && tabs.current != nil) == paper else { return }
                lifted = paper
              } }
              DispatchQueue.main.asyncAfter(deadline: .now() + m.seconds + 0.15) {
                guard (panes && tabs.current != nil) == paper else { return }
                if paper { libraryAway = true } else { pagesKept = false }
              }
            }
        }
        .padding(Frame.inset)
      }
      UpdateDrop(shown: sideOut)
    }
    .coordinateSpace(.named("papersWindow"))
    .ignoresSafeArea()
    .onChange(of: place) { selection = []; personChosen = []; pick.place = nil; settle() }
    .onChange(of: shelf.info.pinnedPlaces) { settle() }
    .background(FindingWatch(finding: finding, typed: typed))
    .onChange(of: fullText.version, initial: true) { shelf.searched = (Search.words(finding.text), fullText.hits) }
    .onChange(of: listKey, initial: true) { search() }
    .onChange(of: finding.came) { TableLook.refresh() }
    /* after the table has taken the new order into its rows, which chosenKeys reads */
    .onChange(of: order) { DispatchQueue.main.async { let keys = chosenKeys; shelf.chosen = keys; shelf.chosenRows = chosenRows(keys) } }
    .onChange(of: personChosen) { shelf.chosenPeople = personChosen.sorted() }
    .onChange(of: tabs.shown) { lookAt(restart: true); if tabs.shown == nil { papersKeys() } }
    .onChange(of: shelf.papers) { lookAt(restart: false) }
    .onChange(of: inspector) { TableRows.refit(after: 0.4) }
    .onChange(of: [AnyHashable(place), AnyHashable(shown.count), AnyHashable(personChosen), AnyHashable(inspector), AnyHashable(page)]) { TableLook.refresh() }
    .task { TableLook.refresh() }
    .onAppear {
      if !arrived { LibraryWindow.arriving = false; DispatchQueue.main.async { arrived = true } }
      QuickLook.shared.listen()
      QuickLook.shared.dark = { [tabs] in tabs.panel?.reader.inverted ?? false }
      var kept: Set<String> = []
      var q = ""
      Kept.restore(shelf.root, &place, &filter, &q, &kept, &page)
      finding.text = q
      settle()
      DispatchQueue.main.async { if !kept.isEmpty { selection = kept } }   /* after the list's own change, which clears it */
    }
    .onChange(of: [AnyHashable(place), AnyHashable(filter), AnyHashable(page)]) {
      Kept.save(shelf.root, place, filter, finding.text, selection, page)
    }
    .background(ChoiceWatch(choice: choice, changed: chosen, paperChanged: choosePage))
    .onChange(of: shelf.showRequest) { _, r in if let r { show(r.target) } }
    .focusedSceneObject(actions)
    .environmentObject(actions)
    .onAppear {
      let shelf = shelf
      actions.addPapers = { adding = true }
      actions.addGiven = { s in shelf.add(Shelf.Adding(text: s)) }
      WindowActions.current = actions
      actions.showPage = { p in
        if panes {
          let paper = tabs.current != nil
          if shelf.panel { PaneViews.store(paper: paper).toggle(p.pane) } else { PaneViews.store(paper: paper).add(p.pane); shelf.togglePanel() }
        } else if shelf.panel && page == p { shelf.togglePanel() } else { page = p; if !shelf.panel { shelf.togglePanel() } }
      }
      actions.openPage = { p in
        if panes { PaneViews.store(paper: tabs.current != nil).add(p.pane) } else { page = p }
        if !shelf.panel { shelf.togglePanel() }
      }
      actions.emptyTrash = { emptyingTrash = true }
      /* the chip is the library's sidebar's: shown first, from a paper's tab too */
      actions.newTag = {
        if shelf.tabs.current != nil { shelf.tabs.show(nil) }
        shelf.setSidebar(true)
        shelf.namingTag = true
      }
      actions.openList = { p in
        if shelf.tabs.current != nil { shelf.tabs.show(nil) }
        place = p; filter = []; finding.text = ""
      }
      actions.find = { searchFold.find() }
      actions.state = {
        ["list": place.rawValue, "search": finding.text, "tagFilter": filter.sorted(),
         "card": shelf.panel ? page.rawValue : "hidden"]
      }
      TableLook.background = { dropped($0) }
    }
    .alert("Empty the Trash?", isPresented: $emptyingTrash) {
      Button("Empty Trash", role: .destructive) { trashSelected = nil; shelf.emptyTrash() }
      Button("Cancel", role: .cancel) {}
    } message: { Text("You can’t undo this action.") }
  }

  /* the chips no longer shown let go, so nothing narrows the list unseen */
  private func settle() {
    if let t = place.tag, !shelf.info.pinnedPlaces.contains(t) { place = .all }
    let info = shelf.info, rows = Set(info.pinnedPlaces)
    let kept = filter.filter { TagName.chip($0, open: place.tag, rows: rows, away: info.pinnedAway) }
    if kept != filter { filter = kept }
  }

  private func dropped(_ urls: [URL]) -> Bool {
    let files = urls.filter { $0.isFileURL && ["pdf", "bib"].contains($0.pathExtension.lowercased()) }
    let links = urls.filter { !$0.isFileURL }.map(\.absoluteString).filter(Self.namesAPaper)
    guard !(files.isEmpty && links.isEmpty), place != .trash else { return false }
    shelf.add(Shelf.Adding(text: links.joined(separator: "\n"), files: files))
    return true
  }

  private func cards(most: CGFloat, side: CGFloat, widestSide: CGFloat, width: CGFloat) -> some View {
    let t = tabs.current, bare = panes && t != nil
    return HStack(spacing: Frame.inset) {
      if sideOut {
        SideColumn(width: side, most: widestSide, lit: edgeLit, set: { sidebarWidth = Double($0) },
                   ended: { TableRows.refit() }, reset: { TableRows.refit(after: 0.3) }) { sidebarCard(panes ? nil : t) }
          .animation(fade) { $0.opacity(panes && lifted ? 0 : 1) }
          .allowsHitTesting(!bare)
          .modifier(Arrive(index: 0, arrived: arrived)).transition(.move(edge: .leading).combined(with: .opacity))
      }
      /* one card for both: a Group would give each its own card, the one going faded where it was and the one coming
         laid at its end. The papers stay under a paper read, hidden: made again at each return, the table held the main
         thread 119 ms with 50 papers and lost its place */
      /* overlays, so neither sizes the card: as its child the papers, taller than a paper's card, stretched it and the
         whole row past the window's foot */
      ZStack {
      Color.clear
        .overlay(alignment: .topLeading) {
          papersCard
            .frame(width: t == nil ? nil : papersSize.width, height: t == nil ? nil : papersSize.height)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { s in if tabs.current == nil { papersSize = s } }
            .opacity(t == nil || panes ? 1 : 0).allowsHitTesting(t == nil).accessibilityHidden(t != nil)
            .environment(\.underReader, panes ? libraryAway : t != nil)
        }
        .overlay { if t != nil && !bare { readerPage() } }
        .overlay(alignment: .bottom) { if !bare { notices(t) } }
        .overlay(alignment: .top) { if !bare || panes { cardHeader } }
        .modifier(Card())
        /* kept, hidden, under a paper's pages on the wash: the papers stay made (above); with panes faded with the tab */
        .opacity(bare && !panes ? 0 : 1).animation(fade) { $0.opacity(panes && lifted ? 0 : 1) }.allowsHitTesting(!bare)
      /* the pages' room in the window, the whole of which their view takes (body), as Proof's */
      if bare {
        Color.clear
          .overlay(alignment: .bottom) { notices(t) }
          /* the right edge at every step of the right card's slide, as Proof's column's (RoomProbe) */
          .background { EdgeProbe { x in tellRoom(right: width - x) } }
          /* the top only: in an animated change SwiftUI reports the layout's end here at once, and the pages laid out
             at the right edge's end are drawn for a frame before the slide's first step */
          .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { tellRoom(top: $0) }
          .onChange(of: tabs.shown) { if let r = pagesRoom { tabs.panel?.hostRoom(top: r.top, right: r.right) } }
      }
      }
        .modifier(Arrive(index: 1, arrived: arrived))
      if inspector {
        ChosenCard(choice: choice) { selected, papers in
          PaperCard(place: t == nil ? place : .all, selected: t?.key ?? selected,
                    chosenCount: t != nil ? 1 : place == .people ? personChosen.count : papers,
                    trashSelected: t == nil ? trashSelected : nil, page: $page,
                    person: t == nil && personChosen.count == 1 ? personChosen.first.flatMap(shelf.person) : nil,
                    panes: panes, reading: t != nil, panelButton: !tabs.stripIn)
        }
          .environment(\.readingPanel, t != nil ? tabs.panel : nil)
          .frame(width: right(most))
          .animation(Frame.slide, value: paneColumns)   /* a column of views come or gone */
          .overlay(alignment: .leading) {
            let n = CGFloat(paneColumns), gaps = Frame.inset * (n - 1)
            let room = most + Frame.papers, count = paneColumns
            ColumnEdge(side: .leading, width: right(most), least: cardLeast * n + gaps, most: most,
                       standard: max(PaneShare.column(Frame.paneStandard, n: count, room: room), cardLeast) * n + gaps,
                       lit: edgeLit, set: { panelWidth = Double(PaneShare.one(for: ($0 - gaps) / n, n: count, room: room)) }, ended: { TableRows.refit() }, reset: { TableRows.refit(after: 0.3) })
          }
          .modifier(Arrive(index: 2, arrived: arrived))
          .transition(.move(edge: .trailing).combined(with: .opacity))
      }
    }
  }

  private func right(_ most: CGFloat) -> CGFloat {
    /* the main content's and the columns' room: what the columns may take, and the papers' least, or the PDF's */
    let n = CGFloat(paneColumns), c = max(PaneShare.column(max(panelWidth, cardLeast), n: paneColumns, room: most + Frame.papers), cardLeast)
    return min(c * n + Frame.inset * (n - 1), most)
  }
  /* a view's card in panes holds one view's buttons, the paper card every page's */
  private var cardLeast: CGFloat { panes ? Frame.paneLeast : Frame.card }

  private func tellRoom(top: CGFloat? = nil, right: CGFloat? = nil) {
    guard let p = tabs.panel else { return }
    p.hostRoom(top: top, right: right)
    pagesRoom = (p.model.roomTop, p.model.roomRight)
  }

  /* where a view ends across the window, said at every step as it is resized: AppKit lays out again a view whose size
     changes, not one only moved */
  private struct EdgeProbe: NSViewRepresentable {
    let report: (CGFloat) -> Void
    final class Probe: NSView {
      var report: (CGFloat) -> Void = { _ in }
      override func layout() { super.layout(); report(convert(NSPoint(x: bounds.maxX, y: 0), to: nil).x) }
      override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> Probe { let p = Probe(); p.report = report; return p }
    func updateNSView(_ p: Probe, context: Context) { p.report = report }
  }

  /* a card coming in after Welcome, out of a blur, a little low and small, each 50 ms after the one before, after Emil
     Kowalski's enter rules; with Reduce Motion faded only */
  private struct Arrive: ViewModifier {
    let index: Int, arrived: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View {
      let moving = !arrived && !still
      content
        .blur(radius: moving ? 10 : 0)
        .scaleEffect(moving ? 0.985 : 1)
        .offset(y: moving ? 8 : 0)
        .opacity(arrived ? 1 : 0)
        .animation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.5).delay(Double(index) * 0.05), value: arrived)
    }
  }

  /* ---------- the three cards ---------- */

  /* the lists do not scroll on under the header line, as Finder's do: a scroll view there draws its top rows above the
     card's edge, and no clip reaches them */
  private func sidebarCard(_ t: ReaderTabs.Tab?) -> some View {
    VStack(spacing: 0) {
      HStack {
        /* a newer Papers (Updates.swift): by the window's buttons and on their line, as Proof's */
        if !fullScreen && !strip { Color.clear.frame(width: Frame.lightsSpacer, height: 1).background(LightsLine(dy: $lightsLine)) }
        UpdateBadge(dy: fullScreen || strip ? 0 : lightsLine, space: "papersWindow")
        Spacer()
        CardButton(symbol: "sidebar.left", help: "Hide Sidebar (⌃⌘S)", name: "Hide Sidebar") { shelf.toggleSidebar() }
      }
      .headerLine(.title)   /* Frame.lightsSpacer's start, so what follows it clears the window's buttons */
      if t != nil, let p = tabs.panel { ColumnLists(model: p.model, lists: p.lists) } else { Sidebar(place: $place, pick: pick, filter: $filter, inView: inView) }
    }
    .transaction(value: tabs.shown) { $0.animation = nil }
  }

  private func readerPage() -> some View {
    Group { if let p = tabs.panel { PageSheets(model: p.model, page: p.page) } }
      .onChange(of: tabs.panel?.model.searching == true) { _, on in if on && panes { PaneViews.showForSearch(shelf: shelf) } }
  }

  private var papersCard: some View {
    Group {
      switch place {
      case .people:
        UnderBars { PeopleTable(people: shownPeople, selection: $personChosen, bars: $0) }
          .overlay { if shelf.peopleComing { Opening(what: String(localized: "Gathering people…"), done: shelf.gathering?.done ?? 0, total: shelf.gathering?.total ?? shelf.papers.count, tint: (AppColour(rawValue: colour) ?? .blue).tone) } }
      case .strays: StrayList()
      case .trash: TrashList(selection: $trashSelected, query: finding.text)
      default: UnderBars { PapersTable(list: shown, made: shownKept.value?.key ?? "", selection: Binding(get: { choice.selection }, set: { choice.selection = $0 }), order: $order, bars: $0, found: { choice.table = $0 }) }
      }
    }
    .overlay {
      if !shelf.loaded, let o = shelf.opening {
        Opening(what: shelf.arranging ? String(localized: "Arranging papers…") : String(localized: "Opening library…"), done: o.done, total: o.total, tint: (AppColour(rawValue: colour) ?? .blue).tone,
                note: shelf.arranging ? String(localized: "\(o.total.formatted()) papers") : nil)
      }
    }
    .scrollContentBackground(.hidden)
    /* bars, so the rows scroll on under them */
    /* insets, not safeAreaBars: under a bar macOS 26 draws its scroll edge effect over Papers' own blur (TableLook.edge) */
    .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: Frame.header) }   /* the card's header lies over it (cardHeader) */
    /* the capsule floats over the last rows: as much more room to scroll while it shows, so they can be reached */
    .safeAreaInset(edge: .bottom, spacing: 0) {
      Color.clear.frame(height: capsules == 0 ? 0 : Frame.statusFoot + CGFloat(capsules) * Frame.statusHeight + CGFloat(capsules - 1) * Frame.buttonGap)
    }
    /* added at once with no sheet, as Zotero's */
    .dropDestination(for: URL.self) { urls, _ in dropped(urls) }
    .outsideDropOnly()
    .onPasteCommand(of: [.plainText, .url]) { _ in
      guard place != .trash, let s = NSPasteboard.general.string(forType: .string), Self.namesAPaper(s) else { return }
      shelf.add(Shelf.Adding(text: s))
    }
  }

  private var noticeShown: Bool { shelf.notices.board.shown != .nothing }
  private var capsules: Int { (noticeShown ? 1 : 0) + (shelf.newlyRetracted.isEmpty ? 0 : 1) }
  /* the window's capsules, over the papers or the page, above the reader's own page capsule while that shows: the
     work's, and the retraction's over it; the work's last, so its Show grows over the retraction's */
  @ViewBuilder private func notices(_ t: ReaderTabs.Tab?) -> some View {
    if t != nil, let p = tabs.panel {
      PageCapsuleShown(model: p.reader.pill.model) { page in
        ZStack(alignment: .bottom) {
          RetractionCapsule(under: (page ? 1 : 0) + (noticeShown ? 1 : 0))
          NoticeCapsule(raised: page, edit: editMissed)
        }
      }
    } else {
      ZStack(alignment: .bottom) {
        RetractionCapsule(under: noticeShown ? 1 : 0)
        NoticeCapsule(edit: editMissed)
      }
      /* the strip AppKit lays under a bar at a scroll edge is made as the room under the rows first shows: not given
         its look then, it showed solid white */
      .onChange(of: capsules) { TableLook.refresh() }
    }
  }
  /* a failure's fix: the Add Papers card again, holding what was not found; it lives in the library's header */
  private func editMissed(_ lines: [String]) {
    shelf.notices.dismiss()
    if tabs.current != nil { tabs.show(nil) }
    addText = lines.joined(separator: "\n")
    DispatchQueue.main.async { adding = true }
  }

  static func namesAPaper(_ s: String) -> Bool {
    Lookup.Input.parse(s).contains { if case .title = $0 { return false } else { return true } }
  }

  /* one header for the card, the library's or a paper's parts at its ends, so the compact tabs are one strip laid out
     in place: drawn in each of two headers, the two crossfaded at a switch; laid over both at measured slots, it fell
     out of step with the header as the window or the sidebar moved it */
  private var cardHeader: some View {
    let paper = tabs.current != nil && !panes ? tabs.panel : nil
    return HStack(spacing: 0) {
      if let p = paper { PaperLead(model: p.model, room: !fullScreen && !strip ? Frame.lights + Frame.buttonGap - Frame.titleInset : 0) } else { libraryLead }
      if compact && !tabs.tabs.isEmpty {
        ReaderStrip(tabs: tabs, library: title)
          .frame(maxWidth: .infinity, alignment: .leading).frame(height: ReaderStrip.tall)
          .layoutPriority(1)   /* the room before the header's last parts, not shared with a spacer */
      } else if paper == nil {
        /* as Mail shows a mailbox's */
        HStack(spacing: 10) {
          titleWords
            .lineLimit(1).headerTitle()
            .background {
              titleWords.fixedSize().hidden()
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { titleWidth = $0; fitSearch() }
            }
          Spacer()
        }
        .clipShape(Unfold.Edges())   /* "Searching…", wider than the count it lies over, kept off the buttons */
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { titleRoom = $0; fitSearch() }
      } else {
        Spacer(minLength: 0)
      }
      if let p = paper { paperTrail(p.model) } else { libraryTrail }
    }
    .headerLine(.title)
  }

  private var titleWords: some View {
    HStack(alignment: .firstTextBaseline, spacing: 7) {
      Text(title).font(.title3.weight(.semibold))
      if shelf.loaded { SubtitleOrSearching(said: searchSaid, subtitle: subtitle) }
    }
  }

  private var libraryLead: some View {
    /* opened and closed in step with the sidebar's slide, as Proof's header follows its column (reveal): inserted at
       once, it moved what follows by its whole width before the card had moved */
    Unfold(shown: sidebarShown ? 0 : 1) {
      HStack(spacing: Frame.buttonGap) {
        /* Show Sidebar 78 from the card's edge, where Text puts Show Outline */
        if !fullScreen && !strip { Color.clear.frame(width: Frame.lightsSpacer, height: 1) }
        CardButton(symbol: "sidebar.left", help: "Show Sidebar (⌃⌘S)", name: "Show Sidebar") { shelf.toggleSidebar() }
      }
      .padding(.trailing, Frame.buttonGap)
    }
    .clipShape(Unfold.Edges())
    .allowsHitTesting(!sidebarShown).accessibilityHidden(sidebarShown)
  }

  /* a paper's: the window's buttons' room as its column goes in, and Show Sidebar once it is half in, as Proof's page */
  private struct PaperLead: View {
    @ObservedObject var model: SidebarModel
    let room: CGFloat
    var body: some View {
      HStack(spacing: 0) {
        if model.reveal < 0.5 {
          CardButton(symbol: "sidebar.left", help: "Show Sidebar (⌃⌘S)") { model.toggle() }.padding(.trailing, Frame.buttonGap)
        }
      }
      .padding(.leading, room * (1 - model.reveal))
    }
  }

  private func paperTrail(_ model: SidebarModel) -> some View {
    HStack(spacing: 8) {
      PageSearch(model: model)
      if !inspector { CardButton(symbol: "sidebar.right", help: "Show the paper's panel (⌥⌘I)", name: "Show Panel") { shelf.togglePanel() } }
    }
    .padding(.leading, 8)
  }

  private var libraryTrail: some View {
    HStack(spacing: 10) {
      GlassDropContainer(open: searchShown, spacing: 10) {   /* the glass of the three drawn as one surface, as a toolbar's group is */
        HeaderRow(spacing: 10) {
          if place == .trash {   /* a word, not a trash can, which in the Trash could mean delete this; the red kept for
                                    the confirmation */
            CardButton(title: "Empty", help: "Empty Trash. Items are deleted after 30 days.") { emptyingTrash = true }.meaning(.remove)
              .disabled(shelf.trashed.isEmpty)
              .fixedSize()   /* its word whole: Compact's tabs beside it take the header's room first, and would leave it none */
          } else {
            /* the + grows into the card of what to add, over the papers (GlassDrop.swift, HeaderDrop); while the
               library fades with panes a plain one in its place, which the window's drop layer would leave behind,
               unfaded */
            if panes && pagesKept {
              CardButton(symbol: "plus", help: "Add papers by DOI, arXiv id, title or BibTeX (⌘N)", name: "Add Papers") { adding = true }
            } else {
            HeaderDrop(open: $adding, closesOutside: false) {   /* a click on the papers would drop a lookup under way */
              CardButton(symbol: "plus", help: "Add papers by DOI, arXiv id, title or BibTeX (⌘N)", name: "Add Papers") { adding = true }.meaning(.add)
            } card: {
              AddSheet(tags: Set(filter).union(place.tag.map { [$0] } ?? []).sorted(), text: $addText) { adding = false; addText = "" }
            }
            }
          }
          FoldingSearch(text: Binding(get: { finding.text }, set: { finding.text = $0 }), fold: searchFold, prompt: "Titles, authors, keys, tags", folds: searchFolds,
                        keepsButton: searchKept, width: searchWidth, folded: papersKeys)
          if !inspector && !(panes && tabs.stripIn) { CardButton(symbol: "sidebar.right", help: "Show the paper's panel (⌥⌘I)", name: "Show Panel") { shelf.togglePanel() } }
        }
      }
    }
    .padding(.leading, 10)
  }

  /* its view's width times `shown`, laid out again at every frame of the animation that changes `shown`, the view held
     at the trailing edge, so what follows moves with the width and the view comes out from under the card's edge */
  private struct Unfold: Layout {
    var shown: CGFloat
    var animatableData: CGFloat { get { shown } set { shown = newValue } }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
      guard let v = subviews.first else { return .zero }
      let s = v.sizeThatFits(.unspecified)
      return CGSize(width: s.width * shown, height: s.height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
      guard let v = subviews.first else { return }
      let s = v.sizeThatFits(.unspecified)
      v.place(at: CGPoint(x: bounds.maxX - s.width, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(s))
    }
    struct Edges: Shape {   /* its sides only */
      func path(in r: CGRect) -> Path { Path(r.insetBy(dx: 0, dy: -40)) }
    }
  }

  /* ---------- what is shown ---------- */

  private var title: String { place.title }

  private var subtitle: String {
    place == .trash ? "\(shelf.trashed.count)" : place == .strays ? "\(shelf.strays.count)"
      : place == .people ? (shelf.peopleComing ? "" : "\(shownPeople.count)") + (filter.isEmpty ? "" : " · " + filterName)
      : "\(shown.count)" + (filter.isEmpty ? "" : " · " + filterName)
  }

  /* kept: a redraw asks for it four times or more, and each went through every paper */
  /* the list without the search: a search is made again when it moves */
  private var listKey: String { "\(shelf.papersVersion)|\(place.rawValue)|\(filter.sorted())|\(fullText.version)" }
  private var shownKey: String { "\(listKey)|\(query)" }
  /* the list shown, by the catalog's numbers in the table's order, worked out once: in one pass over the sorted rows,
     where filtering the papers and then finding them in the catalog by key went through every paper twice */
  private var orderKey: String { order.map { "\($0.keyPath)\($0.order == .forward)" }.joined(separator: ",") }
  private var shown: [Int32] {
    let key = "\(shownKey)|\(orderKey)", catalog = shelf.catalog
    if let k = shownKept.value, k.key == key { return k.numbers }
    /* a search is made off the main thread (search()): made here, every letter held the keys 0.6 s at 20,000 papers */
    if !Search.words(query).isEmpty {
      guard let f = foundKept.value, f.key == shownKey else { return shownKept.value?.numbers ?? [] }
      let numbers = catalog.list(of: f.papers, sortedBy: order)
      shownKept.value = (key, numbers, f.tags)
      return numbers
    }
    /* the whole library: its tags as they are, not gone through again */
    if place == .all, filter.isEmpty {
      let numbers = catalog.list(sortedBy: order) { _ in true }
      shownKept.value = (key, numbers, Set(catalog.tagCounts.keys))
      return numbers
    }
    var tags = Set<String>()
    let numbers = catalog.list(sortedBy: order) { p in
      guard place.holds(p), filter.allSatisfy(p.carries) else { return false }
      for t in p.tags { tags.formUnion(TagName.paths(t)) }
      return true
    }
    shownKept.value = (key, numbers, tags)
    return numbers
  }
  @State private var shownKept = Remembered<(key: String, numbers: [Int32], tags: Set<String>)>()
  @State private var foundKept = Remembered<(key: String, papers: [Paper], tags: Set<String>)>()   /* a search's answer, before it is put in order */
  @State private var searchSaid = SearchSaid()   /* an object, so the word alone observes it */
  final class SearchRun: @unchecked Sendable { let key: String; var cancelled = false; init(_ key: String) { self.key = key } }

  /* a letter: what the field holds kept, Spotlight asked, the list searched */
  private func typed() {
    fullText.search(finding.text, in: shelf.root)
    shelf.searched = (Search.words(finding.text), fullText.hits)
    Kept.save(shelf.root, place, filter, finding.text, selection, page)
    search()
  }

  private func search() {
    let text = finding.text, key = "\(listKey)|\(text)", words = Search.words(text)
    if words.isEmpty || foundKept.value?.key == key || [.people, .trash, .strays].contains(place) {
      finding.run?.cancelled = true; finding.run = nil; searchSaid.on = false
      if finding.shown != text { finding.shown = text }
      return
    }
    finding.run?.cancelled = true
    let run = SearchRun(key)
    finding.run = run
    let papers = shelf.papers, list = place, tags = filter, venues = shelf.venueNames, hits = fullText.hits
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.33) { if finding.run === run { searchSaid.on = true } }
    /* begun a moment after the last letter, as Obsidian's */
    DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.18) {
      guard !run.cancelled else { return }
      let began = Date()
      var out: [Paper] = []
      for (i, p) in papers.enumerated() {
        if i % 512 == 0, run.cancelled { return }
        if list.holds(p), tags.allSatisfy(p.carries), Search.matches(p, words, also: [p.venueShown(own: venues)], inText: hits) { out.append(p) }
      }
      let inView = Set(out.flatMap(\.tags).flatMap(TagName.paths))
      FileWork.say("search", Date().timeIntervalSince(began) * 1000, papers.count, main: false)
      DispatchQueue.main.async {
        guard !run.cancelled, finding.run === run else { return }
        foundKept.value = (run.key, out, inView)
        finding.run = nil; searchSaid.on = false
        finding.shown = text
        finding.came += 1
      }
    }
  }

  private var shownPeople: [Person] {
    /* kept: a redraw asks for it more than once, and each folded every spelling of everyone */
    let key = "\(shelf.papersVersion)|\(shelf.people.count)|\(shelf.peopleComing)|\(filter.sorted())|\(query)"
    if let k = peopleKept.value, k.key == key { return k.people }
    let words = Search.words(query)
    let found = shelf.people.filter { p in
      (words.isEmpty || words.allSatisfy { w in p.spellings.contains { Search.has(Search.fold($0), w) } })
        && filter.allSatisfy { t in p.papers.contains { shelf.paper($0)?.carries(t) ?? false } }
    }
    peopleKept.value = (key, found)
    return found
  }
  @State private var peopleKept = Remembered<(key: String, people: [Person])>()

  private var filterName: String {
    filter.filter { t in !filter.contains { $0.hasPrefix(t + "/") } }.sorted()
      .map { $0.replacingOccurrences(of: "/", with: " › ") }.joined(separator: " + ")
  }

  private var inView: Set<String> { _ = shown; return shownKept.value?.tags ?? [] }

  private func choosePage() {
    guard let f = selected.map(Row.parts)?.file else { return }
    page = f.hasSuffix(".md") ? .note : .info
  }

  /* several papers each their first file, as the Finder's panel steps through several files */
  private func lookAt(restart: Bool, keys: [String]? = nil) {
    guard tabs.current == nil else { return QuickLook.shared.show([], restart: restart) }
    if selection.count > 1 {
      return QuickLook.shared.show((keys ?? chosenKeys).compactMap { k in shelf.paper(k)?.files.first.map { shelf.url(k, $0) } }, restart: restart)
    }
    guard let (key, file) = selected.map(Row.parts), let p = shelf.paper(key) else { return QuickLook.shared.show([], restart: restart) }
    QuickLook.shared.show((file.map { [$0] } ?? p.files).map { shelf.url(key, $0) }, restart: restart)
  }

  private func papersKeys() {
    DispatchQueue.main.async {
      guard let w = NSApp.keyWindow ?? NSApp.mainWindow, let t = QuickLook.papers(in: w), w.firstResponder !== t else { return }
      w.makeFirstResponder(t)
    }
  }

  private func show(_ target: ShowRequest.Target) {
    PersonGlance.shared.close()
    switch target {
    case .papers(let given, let list):
      let keys = given.filter { shelf.paper($0) != nil }
      guard !keys.isEmpty else { return }
      if let list { if place != list || !filter.isEmpty || !finding.text.isEmpty { place = list; filter = []; finding.text = "" } }
      else if [.people, .trash, .strays].contains(place) || !keys.allSatisfy({ shelf.catalog.number(of: $0).map(shown.contains) ?? false }) { place = .all; filter = []; finding.text = "" }
      DispatchQueue.main.async { selection = Set(keys) }   /* after the list's own change, which clears it */
    case .person(let id):
      if place != .people { place = .people }
      DispatchQueue.main.async { personChosen = [id] }
    }
  }

  /* in the table's order, which its rows already are */
  private var chosenKeys: [String] {
    let keys = Set(selection.map { Row.parts($0).key })
    return choice.table?.inOrder(keys) ?? keys.sorted()
  }
  /* a click's work: what the menus copy, Quick Look, what is kept for the next launch, the papers seen */
  private func chosen() {
    let keys = chosenKeys   /* once a click: what follows takes it */
    shelf.chosen = keys; shelf.chosenItems = chosenItems; shelf.chosenRows = chosenRows(keys)
    lookAt(restart: true, keys: keys)
    Kept.save(shelf.root, place, filter, finding.text, selection, page)
    if !selection.isEmpty { shelf.markSeen(selection.map { Row.parts($0).key }) }
    /* alone, its Info page shows the retraction; several chosen (Show's) show none */
    if selection.count == 1, let one = selection.first { shelf.seeRetraction(Row.parts(one).key) }
  }
  private func chosenRows(_ keys: [String]) -> [(key: String, file: String?)] {
    let rows = selection.map(Row.parts)
    return keys.flatMap { k -> [(key: String, file: String?)] in
      let files = shelf.paper(k)?.files ?? []
      return rows.filter { $0.key == k }.sorted { a, b in (a.file.flatMap { files.firstIndex(of: $0) } ?? -1) < (b.file.flatMap { files.firstIndex(of: $0) } ?? -1) }
    }
  }
  private var chosenItems: [(key: String, file: String?)] {
    PapersTable.toTrash(selection.compactMap { Row($0, in: shelf) }).map { ($0.paper.key, $0.file) }
  }

  private var edgeLit: Bool {
    return false
  }

}

/* where the window was, given back at the next launch, as the HIG's launching asks: app settings rather than the
   scene's storage, which macOS gives back only when it restores windows, off by default */
enum Kept {
  private static let d = UserDefaults.standard
  private static func all() -> [String: [String: Any]] { d.dictionary(forKey: "kept") as? [String: [String: Any]] ?? [:] }
  static func restore(_ root: URL, _ place: inout Place, _ filter: inout Set<String>, _ query: inout String, _ selection: inout Set<String>, _ page: inout CardPage) {
    guard let k = all()[Library.abbreviate(root)] else { return }
    if let p = (k["place"] as? String).flatMap(Place.init(rawValue:)) { place = p }
    filter = Set(k["tags"] as? [String] ?? [])
    query = k["query"] as? String ?? ""
    selection = Set(k["selection"] as? [String] ?? [])
    if let p = (k["page"] as? String).flatMap(CardPage.init(rawValue:)) { page = p }
  }
  static func save(_ root: URL, _ place: Place, _ filter: Set<String>, _ query: String, _ selection: Set<String>, _ page: CardPage) {
    var kept = all()
    kept[Library.abbreviate(root)] = ["place": place.rawValue, "tags": filter.sorted(), "query": query,
                                      "selection": selection.sorted(), "page": page.rawValue]
    d.set(kept, forKey: "kept")
  }
}

/* a drag begun in Papers refused: the table's rows are dragged with their PDFs, which the list and the card would add
   again */
@available(macOS 26, *)
enum OutsideDrop {
  static func only(_ session: DropSession) -> DropConfiguration {
    DropConfiguration(operation: session.localSession == nil ? .copy : .forbidden)
  }
}
extension View {
  /// DropConfiguration is macOS 26's: below it a drag begun in Papers is taken as any other
  @ViewBuilder func outsideDropOnly() -> some View {
    if #available(macOS 26, *) { dropConfiguration(OutsideDrop.only) } else { self }
  }
}

/* kept between redraws without drawing again when it changes */
final class Remembered<T> { var value: T? }

struct SubtitleOrSearching: View {
  @ObservedObject var said: SearchSaid
  let subtitle: String
  var body: some View {
    /* both in one place, so saying it lays nothing out again: a header changing its width laid the whole card out, the
       table with it. The word over the count, so that the title's width is its own and the count's */
    Text(subtitle).foregroundStyle(.secondary).opacity(said.on ? 0 : 1)
      .overlay(alignment: .leading) { Text("Searching…").foregroundStyle(.secondary).fixedSize().opacity(said.on ? 1 : 0) }
  }
}

/* the window's papers chosen, observed apart from the window */
@MainActor @Observable final class Finding {
  /// What the search field holds.
  var text = ""
  /// The query the list shown answers: set once its answer is in, so the window is made again once a search, not at
  /// every letter.
  var shown = ""
  /// Moves when a search's answer is kept.
  var came = 0
  @ObservationIgnored var run: LibraryWindow.SearchRun?
}

/* a letter typed: what follows from it, read here so that the window is not made again for it */
private struct FindingWatch: View {
  let finding: Finding
  let typed: () -> Void
  var body: some View {
    Color.clear.frame(width: 0, height: 0).onChange(of: finding.text) { typed() }
  }
}

@MainActor @Observable final class Choice {
  var selection: Set<Row.ID> = []
  @ObservationIgnored weak var table: PapersTable.Coordinator?
}

/* the paper the card shows when one is chosen (also with its own file rows), and how many papers are */
private struct ChosenCard<Content: View>: View {
  let choice: Choice
  @ViewBuilder let content: (_ selected: Row.ID?, _ papers: Int) -> Content
  var body: some View {
    let s = choice.selection, papers = Set(s.map { Row.parts($0).key })
    content(s.count == 1 ? s.first : papers.count == 1 ? papers.first : nil, papers.count)
  }
}

/* the window's work at each change of the papers chosen, read here so that a click does not make the window again */
private struct ChoiceWatch: View {
  let choice: Choice
  let changed: () -> Void
  let paperChanged: () -> Void
  private var paper: Row.ID? {
    let s = choice.selection, papers = Set(s.map { Row.parts($0).key })
    return s.count == 1 ? s.first : papers.count == 1 ? papers.first : nil
  }
  var body: some View {
    Color.clear.frame(width: 0, height: 0)
      .onChange(of: choice.selection, initial: true) { changed() }
      .onChange(of: paper) { paperChanged() }
  }
}
