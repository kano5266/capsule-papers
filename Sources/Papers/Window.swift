/* the library window, three cards on a blur of the desktop: the lists, the papers, the paper */
import AppKit
import SwiftUI
import CommonRules
import PapersCore

struct LibraryWindow: View {
  /* set by Welcome as it ends: the cards then come in one after another, once */
  static var arriving = false
  @EnvironmentObject var shelf: Shelf
  @EnvironmentObject var libraries: Libraries
  @ObservedObject var tabs: ReaderTabs
  @State private var arrived = !LibraryWindow.arriving
  @State private var papersSize = CGSize(width: 600, height: 600)   /* kept while the papers are hidden under a paper read */
  @StateObject private var actions = WindowActions()
  @State private var place: Place = .all
  @State private var filter: Set<String> = []
  @State private var query = ""
  @StateObject private var fullText = FullText()   /* the query's words in the files' text, by Spotlight */
  @State private var selection: Set<Row.ID> = []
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
  @State private var addFiles: [URL] = []
  @State private var addText = ""   /* a DOI, an arXiv id, BibTeX */
  @State private var emptyingTrash = false
  @State private var creatingTag = false   /* the window's, so New Tag… works with no sidebar shown */
  @State private var newTagName = ""
  @Environment(\.openSettings) private var openSettings

  private var inspector: Bool { shelf.panel }   /* the model's, so it animates */
  private var sidebarShown: Bool { shelf.sidebar }
  private var sideOut: Bool { tabs.current == nil ? sidebarShown : tabs.columnOut }
  @State private var fullScreen = false
  @AppStorage("panelWidth") private var panelWidth: Double = Frame.panel
  @AppStorage("sidebarWidth") private var sidebarWidth: Double = Frame.sidebar
  @AppStorage("colour") private var colour = AppColour.blue.rawValue
  @AppStorage(ReaderTabs.layoutKey) private var tabLayout = "compact"
  private var compact: Bool { tabLayout == "compact" }
  private var strip: Bool { !compact && !tabs.tabs.isEmpty }
  @AppStorage("searchButton") private var searchKept = true   /* Settings' Show search */
  private var tabsInHeader: Bool { compact && !tabs.tabs.isEmpty }
  /* the search a round button beside the tabs, growing into the field, as a paper's does */
  private var searchFolds: Bool { tabsInHeader || !searchKept }
  private var searchShown: Bool { !searchFolds || searchOpen || !query.isEmpty }
  @State private var searchOpen = false
  @State private var focusField: (() -> Void)?
  @State private var focusOnShow = false
  @Namespace private var searchGlass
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
      /* the window's top strip the title bar's wherever nothing over it takes the press (Frame.swift, TitleBand) */
      TitleBand()
        .frame(height: top)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
      TitleStrip(height: fullScreen ? 0 : top).frame(width: 0, height: 0)
      GeometryReader { geo in
        let room = geo.size.width - Frame.inset * (sideOut ? 4 : 3) - Frame.papers
        let widestSide = max(Frame.columnLeast, min(Frame.columnMost, room - (inspector ? Frame.card : 0)))
        let side = min(max(sidebarWidth, Frame.columnLeast), widestSide)
        let most = max(Frame.card, room - (sideOut ? side : 0))
        VStack(spacing: 0) {
          /* always there, so neither the strip nor its room is taken out mid-motion: a view taken out is frozen, and
             the strip going up stopped where the room's removal caught it */
          HStack(spacing: 0) {
            if !fullScreen { Color.clear.frame(width: 78, height: 1) }   /* the window's buttons' room, as on the papers' header */
            if !compact { ReaderStrip(tabs: tabs) }
            Spacer(minLength: Frame.inset)
          }
          .frame(height: ReaderStrip.tall)
          /* the strip's glass is drawn apart from what lies on it, and without this came ahead of the tabs */
          .geometryGroup()
          .offset(y: tabs.stripIn ? 0 : -(ReaderStrip.gap + ReaderStrip.tall + 1))
          .allowsHitTesting(tabs.stripIn).accessibilityHidden(!tabs.stripIn)
          /* macOS puts the window's buttons 26 down in this window */
          .padding(.top, ReaderStrip.gap - Frame.inset)
          .frame(height: !strip ? 0 : ReaderStrip.tall + 2 * ReaderStrip.gap - Frame.inset, alignment: .top)
          cards(most: most, side: side, widestSide: widestSide)
        }
        .padding(Frame.inset)
      }
    }
    .ignoresSafeArea()
    .onChange(of: place) { selection = []; personChosen = []; settle() }
    .onChange(of: shelf.info.pinnedPlaces) { settle() }
    .onChange(of: query) { fullText.search(query, in: shelf.root) }
    .onChange(of: "\(query)|\(fullText.version)", initial: true) { shelf.searched = (Search.words(query), fullText.hits) }
    .onChange(of: shownKey, initial: true) { search() }
    .onChange(of: searchCame) { TableLook.refresh() }
    .onChange(of: selection) { shelf.chosen = chosenKeys; shelf.chosenItems = chosenItems; shelf.chosenRows = chosenRows }
    .onChange(of: order) { shelf.chosen = chosenKeys; shelf.chosenRows = chosenRows }
    .onChange(of: personChosen) { shelf.chosenPeople = personChosen.sorted() }
    .onChange(of: selected) { choosePage() }
    .onChange(of: selection, initial: true) { lookAt(restart: true) }
    .onChange(of: tabs.shown) { lookAt(restart: true); if tabs.shown == nil { papersKeys() } }
    .onChange(of: shelf.papers) { lookAt(restart: false) }
    .onChange(of: inspector) { TableRows.refit(after: 0.4) }
    .onChange(of: [AnyHashable(place), AnyHashable(shown.count), AnyHashable(selection), AnyHashable(personChosen), AnyHashable(inspector), AnyHashable(page)]) { TableLook.refresh() }
    .task { TableLook.refresh() }
    .background(SettingsHandover())
    .alert("New Tag", isPresented: $creatingTag) {
      TextField("Name", text: $newTagName)
      Button("Create") { shelf.newTag(newTagName) }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Use / to nest a tag, as in DRL paper/related work.")
    }
    .onAppear {
      if !arrived { LibraryWindow.arriving = false; DispatchQueue.main.async { arrived = true } }
      QuickLook.shared.listen()
      QuickLook.shared.dark = { [tabs] in tabs.panel?.reader.inverted ?? false }
      var kept: Set<String> = []
      Kept.restore(shelf.root, &place, &filter, &query, &kept, &page)
      settle()
      DispatchQueue.main.async { if !kept.isEmpty { selection = kept } }   /* after the list's own change, which clears it */
    }
    .onChange(of: [AnyHashable(place), AnyHashable(filter), AnyHashable(query), AnyHashable(selection), AnyHashable(page)]) {
      Kept.save(shelf.root, place, filter, query, selection, page)
    }
    .onChange(of: selection) { shelf.markSeen(selection.map { Row.parts($0).key }) }
    .onChange(of: shelf.showRequest) { _, r in if let r { show(r.target) } }
    .focusedSceneObject(actions)
    .environmentObject(actions)
    .onAppear {
      let shelf = shelf
      actions.addPapers = { addFiles = []; adding = true }
      actions.addGiven = { s in addFiles = []; addText = s; adding = true }
      WindowActions.current = actions
      actions.showPage = { p in
        if shelf.panel && page == p { shelf.togglePanel() } else { page = p; if !shelf.panel { shelf.togglePanel() } }
      }
      actions.openPage = { p in page = p; if !shelf.panel { shelf.togglePanel() } }
      actions.emptyTrash = { emptyingTrash = true }
      actions.newTag = { newTagName = ""; creatingTag = true }
      actions.find = { if searchShown, let f = focusField { f() } else { openSearch() } }
      TableLook.background = { dropped($0) }
    }
    .alert("Empty the Trash?", isPresented: $emptyingTrash) {
      Button("Empty Trash", role: .destructive) { trashSelected = nil; shelf.emptyTrash() }
      Button("Cancel", role: .cancel) {}
    } message: { Text("You can’t undo this action.") }
    /* the first sentence the title, the rest under it, as the HIG's alerts */
    .alert(Self.split(shelf.notice ?? "").title, item: $shelf.notice) { _ in
      if shelf.noticeSettings { Button("Open Settings") { openSettings() } }
      Button("OK") {}
    } message: { n in
      Text(Self.split(n).rest)
    }
    .onChange(of: shelf.notice) { _, n in if n == nil { shelf.noticeSettings = false } }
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
    shelf.addDropped(files: files, links: links)
    return true
  }

  private func cards(most: CGFloat, side: CGFloat, widestSide: CGFloat) -> some View {
    let t = tabs.current
    return HStack(spacing: Frame.inset) {
      if sideOut {
        sidebarCard(t).frame(width: side)
          .overlay(alignment: .trailing) {
            ColumnEdge(side: .trailing, width: side, least: Frame.columnLeast, most: widestSide, standard: Frame.sidebar,
                       lit: edgeLit, set: { sidebarWidth = Double($0) }, ended: { TableRows.refit() }, reset: { TableRows.refit(after: 0.3) })
          }
          .modifier(Arrive(index: 0, arrived: arrived)).transition(.move(edge: .leading).combined(with: .opacity))
      }
      /* one card for both: a Group would give each its own card, the one going faded where it was and the one coming
         laid at its end. The papers stay under a paper read, hidden: made again at each return, the table held the main
         thread 119 ms with 50 papers and lost its place */
      /* overlays, so neither sizes the card: as its child the papers, taller than a paper's card, stretched it and the
         whole row past the window's foot */
      Color.clear
        .overlay(alignment: .topLeading) {
          papersCard
            .frame(width: t == nil ? nil : papersSize.width, height: t == nil ? nil : papersSize.height)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { s in if tabs.current == nil { papersSize = s } }
            .opacity(t == nil ? 1 : 0).allowsHitTesting(t == nil).accessibilityHidden(t != nil)
            .environment(\.underReader, t != nil)
        }
        .overlay { if t != nil { readerPage() } }
        .overlay(alignment: .top) { cardHeader }
        .modifier(Card())
        .modifier(Arrive(index: 1, arrived: arrived))
      if inspector {
        PaperCard(place: t == nil ? place : .all, selected: t?.key ?? selected,
                  chosenCount: t != nil ? 1 : place == .people ? personChosen.count : Set(selection.map { Row.parts($0).key }).count,
                  trashSelected: t == nil ? trashSelected : nil, page: $page,
                  person: t == nil && personChosen.count == 1 ? personChosen.first.flatMap(shelf.person) : nil)
          .frame(width: min(max(panelWidth, Frame.card), most))
          .overlay(alignment: .leading) {
            ColumnEdge(side: .leading, width: min(max(panelWidth, Frame.card), most), least: Frame.card, most: most, standard: Frame.panel,
                       lit: edgeLit, set: { panelWidth = Double($0) }, ended: { TableRows.refit() }, reset: { TableRows.refit(after: 0.3) })
          }
          .modifier(Arrive(index: 2, arrived: arrived))
          .transition(.move(edge: .trailing).combined(with: .opacity))
      }
    }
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
        Spacer()
        CardButton(symbol: "sidebar.left", help: "Hide Sidebar (⌃⌘S)", name: "Hide Sidebar") { shelf.toggleSidebar() }
      }
      .modifier(ContentHeader())
      if t != nil, let p = tabs.panel { ColumnLists(model: p.model, lists: p.lists) } else { Sidebar(place: $place, filter: $filter, inView: inView) }
    }
    .transaction(value: tabs.shown) { $0.animation = nil }
    .modifier(Card(faint: true))
  }

  private func readerPage() -> some View {
    Group { if let p = tabs.panel { PageSheets(model: p.model, page: p.page) } }
  }

  private var papersCard: some View {
    Group {
      switch place {
      case .people:
        UnderBars { PeopleTable(people: shownPeople, selection: $personChosen, bars: $0) }
          .overlay { if shelf.peopleComing { Opening(what: String(localized: "Gathering people…"), done: shelf.gathering?.done ?? 0, total: shelf.gathering?.total ?? shelf.papers.count, tint: (AppColour(rawValue: colour) ?? .blue).tone) } }
      case .strays: StrayList()
      case .trash: TrashList(selection: $trashSelected, query: query)
      default: UnderBars { PapersTable(papers: shown, made: shownKept.value?.key ?? "", selection: $selection, order: $order, bars: $0) }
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
    .safeAreaBar(edge: .top, spacing: 0) { Color.clear.frame(height: Frame.header) }   /* the card's header lies over it (cardHeader) */
    .safeAreaBar(edge: .bottom, spacing: 0) { papersFooter }
    /* added at once with no sheet, as Zotero's */
    .dropDestination(for: URL.self) { urls, _ in dropped(urls) }
    .dropConfiguration(OutsideDrop.only)
    .onPasteCommand(of: [.plainText, .url]) { _ in
      guard place != .trash, let s = NSPasteboard.general.string(forType: .string), Self.namesAPaper(s) else { return }
      addFiles = []; addText = s; adding = true
    }
  }

  /* the list's own work said at its foot, not in its header or the sidebar's */
  @ViewBuilder private var papersFooter: some View {
    let busy = shelf.adding.map { (true, $0) } ?? shelf.copying.map { (true, $0) } ?? shelf.finding.map { (false, $0) }
    Group {
      if let (adding, n) = busy {
        let at = min(n.done + 1, n.total)
        HStack(spacing: 8) {
          ProgressView().controlSize(.small)
          Text(adding ? String(localized: "Adding… \(at) of \(n.total)") : String(localized: "Finding PDFs… \(at) of \(n.total)")).monospacedDigit()
        }
      } else if let said = shelf.report {
        Label(said, systemImage: "checkmark.circle").labelStyle(.titleAndIcon)
      }
    }
    .font(.callout).foregroundStyle(.secondary)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.leading, 16).padding(.trailing, 12)
    .frame(height: busy == nil && shelf.report == nil ? 0 : 34)
    .clipped()
    .animation(.smooth(duration: 0.2), value: busy == nil && shelf.report == nil)
    /* the strip AppKit lays under a bar at a scroll edge is made as the footer first shows: not given its look then, it
       showed solid white */
    .onChange(of: busy == nil && shelf.report == nil) { TableLook.refresh() }
  }

  static func split(_ s: String) -> (title: String, rest: String) {
    guard let r = s.range(of: #"[.:]\s+|[。：]"#, options: .regularExpression), r.upperBound < s.endIndex else { return (s, "") }   /* 。 and ： a translation's */
    let head = String(s[..<r.lowerBound]) + (s[r.lowerBound] == "." ? "." : s[r.lowerBound] == "。" ? "。" : "")
    return (head, String(s[r.upperBound...]))
  }

  static func namesAPaper(_ s: String) -> Bool {
    Lookup.Input.parse(s).contains { if case .title = $0 { return false } else { return true } }
  }

  /* one header for the card, the library's or a paper's parts at its ends, so the compact tabs are one strip laid out
     in place: drawn in each of two headers, the two crossfaded at a switch; laid over both at measured slots, it fell
     out of step with the header as the window or the sidebar moved it */
  private var cardHeader: some View {
    let paper = tabs.current != nil ? tabs.panel : nil
    return HStack(spacing: 0) {
      if let p = paper { PaperLead(model: p.model, room: !fullScreen && !strip ? 78 - 16 : 0) } else { libraryLead }
      if compact && !tabs.tabs.isEmpty {
        ReaderStrip(tabs: tabs, library: title)
          .frame(maxWidth: .infinity, alignment: .leading).frame(height: ReaderStrip.tall)
          .layoutPriority(1)   /* the room before the header's last parts, not shared with a spacer */
      } else if paper == nil {
        /* as Mail shows a mailbox's */
        HStack(spacing: 10) {
          HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(title).font(.title3.weight(.semibold))
            if shelf.loaded { SubtitleOrSearching(said: searchSaid, subtitle: subtitle) }
          }
          .lineLimit(1).headerTitle()
          Spacer()
        }
      } else {
        Spacer(minLength: 0)
      }
      if let p = paper { paperTrail(p.model) } else { libraryTrail }
    }
    .modifier(ContentHeader())
  }

  private var libraryLead: some View {
    /* opened and closed in step with the sidebar's slide, as Proof's header follows its column (reveal): inserted at
       once, it moved what follows by its whole width before the card had moved */
    Unfold(shown: sidebarShown ? 0 : 1) {
      HStack(spacing: 10) {
        /* Show Sidebar 78 from the card's edge, where Text puts Show Outline */
        if !fullScreen && !strip { Color.clear.frame(width: 78 - 16 - 10, height: 1) }
        CardButton(symbol: "sidebar.left", help: "Show Sidebar (⌃⌘S)", name: "Show Sidebar") { shelf.toggleSidebar() }
      }
      .padding(.trailing, 10)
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
          CardButton(symbol: "sidebar.left", help: "Show Sidebar (⌃⌘S)") { model.toggle() }.padding(.trailing, 8)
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
      /* said quietly, not as an alert */
      if let k = shelf.newlyRetracted.first {
        Button {
          shelf.select(k)
          shelf.newlyRetracted = []
        } label: {
          Label(inflected("^[\(shelf.newlyRetracted.count) paper](inflect: true) newly retracted"),
                systemImage: "exclamationmark.octagon.fill")
            .font(.callout).foregroundStyle(.red)
        }
        .buttonStyle(.plain)
      }
      GlassDropContainer(open: searchShown, spacing: 10) {   /* the glass of the three drawn as one surface, as a toolbar's group is */
        HeaderRow(spacing: 10) {
          if place == .trash {   /* a word, not a trash can, which in the Trash could mean delete this; the red kept for
                                    the confirmation */
            CardButton(title: "Empty", help: "Empty Trash. Items are deleted after 30 days.") { emptyingTrash = true }
              .disabled(shelf.trashed.isEmpty)
          } else {
            /* the + grows into the card of what to add, over the papers (Frame.swift, HeaderDrop) */
            HeaderDrop(open: $adding, closesOutside: false) {   /* a click on the papers would drop a lookup under way */
              CardButton(symbol: "plus", help: "Add papers by DOI, arXiv id, title or BibTeX (⌘N)", name: "Add Papers") { addFiles = []; adding = true }
            } card: {
              AddSheet(tags: Set(filter).union(place.tag.map { [$0] } ?? []).sorted(), files: addFiles, text: addSheetText) { adding = false; addFiles = []; addText = "" }
            }
          }
          HStack(spacing: 0) {
            if searchShown {
              SearchField(text: $query, prompt: "Titles, authors, keys, tags", find: { f in
                focusField = f
                if focusOnShow { focusOnShow = false; DispatchQueue.main.async { f() } }
              }, exit: { if searchFolds { closeSearch() } }, joined: searchFolds)
              .frame(width: searchFolds ? 240 - Frame.button : 240)   /* the open search one length, its button with it when it folds */
              .glassEffectID("field", in: searchGlass).glassEffectUnion(id: "search", namespace: searchGlass)
            }
            if searchFolds && (searchKept || searchShown) {
              /* the button stays and changes: glass joined to the field and taken away while it is open stayed over its
                 place, taking the clicks (GlassDrop) */
              let clears = !query.isEmpty
              CardButton(symbol: clears ? "xmark.circle.fill" : searchShown ? "xmark" : "magnifyingglass",
                         help: clears ? "Clear the search" : searchShown ? "Done (Esc)" : "Search (⌘F)",
                         name: clears ? "Clear Search" : searchShown ? "Done" : "Search", tint: clears ? .secondary : nil, small: searchShown, mark: clears) {
                if clears { query = ""; focusField?() } else if searchShown { closeSearch() } else { openSearch() }
              }
              .glassEffectID("button", in: searchGlass).glassEffectUnion(id: "search", namespace: searchGlass)
            }
          }
          if !inspector { CardButton(symbol: "sidebar.right", help: "Show the paper's panel (⌥⌘I)", name: "Show Panel") { shelf.togglePanel() } }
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

  private func openSearch() {
    focusOnShow = true
    withAnimation(SidebarModel.glassMotion) { searchOpen = true }
  }
  private func closeSearch() {
    query = ""
    withAnimation(SidebarModel.glassMotion) { searchOpen = false }
    papersKeys()
  }

  /* ---------- what is shown ---------- */

  private var title: String { place.title }

  private var subtitle: String {
    place == .trash ? "\(shelf.trashed.count)" : place == .strays ? "\(shelf.strays.count)"
      : place == .people ? (shelf.peopleComing ? "" : "\(shownPeople.count)") + (filter.isEmpty ? "" : " · " + filterName)
      : "\(shown.count)" + (filter.isEmpty ? "" : " · " + filterName)
  }

  /* kept: a redraw asks for it four times or more, and each went through every paper */
  private var shownKey: String { "\(shelf.libraryVersion)|\(place.rawValue)|\(filter.sorted())|\(query)|\(fullText.version)" }
  private var shown: [Paper] {
    let key = shownKey
    if let k = shownKept.value, k.key == key { return k.papers }
    /* a search is made off the main thread (search()): made here, every letter held the keys 0.6 s at 20,000 papers */
    if !Search.words(query).isEmpty { return shownKept.value?.papers ?? [] }
    let papers = shelf.papers.filter { p in place.holds(p) && filter.allSatisfy(p.carries) }
    shownKept.value = (key, papers, Set(papers.flatMap(\.tags).flatMap(TagName.paths)))
    return papers
  }
  @State private var shownKept = Remembered<(key: String, papers: [Paper], tags: Set<String>)>()
  @State private var searching: SearchRun?   /* the search under way, cancelled by the next letter */
  @State private var searchSaid = SearchSaid()   /* an object, so the word alone observes it */
  @State private var searchCame = 0          /* a search's answer kept: the window drawn again */
  final class SearchRun: @unchecked Sendable { let key: String; var cancelled = false; init(_ key: String) { self.key = key } }

  private func search() {
    let key = shownKey, words = Search.words(query)
    if words.isEmpty || shownKept.value?.key == key { searching?.cancelled = true; searching = nil; searchSaid.on = false; return }
    searching?.cancelled = true
    let run = SearchRun(key)
    searching = run
    let papers = shelf.papers, list = place, tags = filter, venues = shelf.venueNames, hits = fullText.hits
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.33) { if searching === run { searchSaid.on = true } }
    /* begun a moment after the last letter, as Obsidian's */
    DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.18) {
      guard !run.cancelled else { return }
      var out: [Paper] = []
      for (i, p) in papers.enumerated() {
        if i % 512 == 0, run.cancelled { return }
        if list.holds(p), tags.allSatisfy(p.carries), Search.matches(p, words, also: [p.venueShown(own: venues)], inText: hits) { out.append(p) }
      }
      let inView = Set(out.flatMap(\.tags).flatMap(TagName.paths))
      DispatchQueue.main.async {
        guard !run.cancelled, searching === run else { return }
        shownKept.value = (run.key, out, inView)
        searching = nil; searchSaid.on = false
        searchCame += 1
      }
    }
  }

  private var shownPeople: [Person] {
    /* kept: a redraw asks for it more than once, and each folded every spelling of everyone */
    let key = "\(shelf.libraryVersion)|\(shelf.people.count)|\(shelf.peopleComing)|\(filter.sorted())|\(query)"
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
  private func lookAt(restart: Bool) {
    guard tabs.current == nil else { return QuickLook.shared.show([], restart: restart) }
    if selection.count > 1 {
      return QuickLook.shared.show(chosenKeys.compactMap { k in shelf.paper(k)?.files.first.map { shelf.url(k, $0) } }, restart: restart)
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
    case .paper(let key):
      guard shelf.paper(key) != nil else { return }
      if [.people, .trash, .strays].contains(place) || !shown.contains(where: { $0.key == key }) { place = .all; filter = []; query = "" }
      DispatchQueue.main.async { selection = [key] }   /* after the list's own change, which clears it */
    case .person(let id):
      if place != .people { place = .people }
      DispatchQueue.main.async { personChosen = [id] }
    }
  }

  private var chosenKeys: [String] {
    let keys = Set(selection.map { Row.parts($0).key })
    return PapersTable.ordered(shown.filter { keys.contains($0.key) }, by: order, venues: shelf.venueNames).map(\.key)
  }
  private var chosenRows: [(key: String, file: String?)] {
    let rows = selection.map(Row.parts)
    return chosenKeys.flatMap { k -> [(key: String, file: String?)] in
      let files = shelf.paper(k)?.files ?? []
      return rows.filter { $0.key == k }.sorted { a, b in (a.file.flatMap { files.firstIndex(of: $0) } ?? -1) < (b.file.flatMap { files.firstIndex(of: $0) } ?? -1) }
    }
  }
  private var chosenItems: [(key: String, file: String?)] {
    PapersTable.toTrash(selection.compactMap { Row($0, in: shelf) }).map { ($0.paper.key, $0.file) }
  }

  private var addSheetText: String {
    return addText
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
enum OutsideDrop {
  static func only(_ session: DropSession) -> DropConfiguration {
    DropConfiguration(operation: session.localSession == nil ? .copy : .forbidden)
  }
}

/* kept between redraws without drawing again when it changes */
final class Remembered<T> { var value: T? }

struct SubtitleOrSearching: View {
  @ObservedObject var said: SearchSaid
  let subtitle: String
  var body: some View {
    /* both in one place, so saying it lays nothing out again: a header changing its width laid the whole card out, the
       table with it */
    ZStack(alignment: .leading) {
      Text(subtitle).foregroundStyle(.secondary).opacity(said.on ? 0 : 1)
      Text("Searching…").foregroundStyle(.secondary).opacity(said.on ? 1 : 0)
    }
  }
}
