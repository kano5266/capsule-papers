/* a paper's PDF read in a tab, in Proof's reader (ReaderPanel, hosted). A reader is kept for each tab shown lately, so
   a tab shown again is a cut with nothing read or laid out again; past the count the least lately shown reader is
   switched to the tab's PDF (Reader.switchFile) */
import AppKit
import Combine
import SwiftUI
import PapersCore

@MainActor final class ReaderTabs: ObservableObject {
  /* its place and zoom are the reader's, kept for each file (Reader.remember) */
  @MainActor final class Tab: Identifiable {
    let id: URL   /* the PDF */
    let key: String
    var pane: Pane?, query = ""
    /* a Chat citation to light once the tab's PDF is read, then let go */
    var cite: ChatCite?
    init(id: URL, key: String) { self.id = id; self.key = key }
  }

  nonisolated static let reader = NSUserInterfaceItemIdentifier("reader")
  /* Safari's two layouts by name, Separate and Compact; Compact the default */
  nonisolated static let layoutKey = "tabLayout"
  static var compact: Bool { (UserDefaults.standard.string(forKey: layoutKey) ?? "compact") == "compact" }
  /* the layout of panes on trial, in Separate only, set in a test copy's defaults */
  nonisolated static let panesKey = "paneLayout"
  static var panes: Bool { UserDefaults.standard.bool(forKey: panesKey) && !compact }
  @Published private(set) var tabs: [Tab] = []
  /* the window's left card (Shelf.sidebar), the reader's column following it; the reader's own opening told back */
  var sidebarOut = true { didSet { if let k = showing, k.started, k.panel.sidebarShown != sidebarOut { k.panel.sidebarShown = sidebarOut } } }
  var onSidebar: ((Bool) -> Void)?
  @Published var shown: URL? {
    didSet {
      guard shown != oldValue else { return }
      if shown == nil { panel?.page.leaving = true }
      keep(); follow()
    }
  }
  var current: Tab? { tabs.first { $0.id == shown } }
  /* Zotero's count (chrome/content/zotero/tabs.js, unloadUnusedTabs): 3 on a Mac with 8 GB or less, else 5, and a
     reader whose tab has not been shown for 24 hours let go. A kept reader measured 50 to 75 MB */
  static let kept: Int = {
    return ProcessInfo.processInfo.physicalMemory <= 8 << 30 ? 3 : 5
  }()
  static let keptFor: TimeInterval = 24 * 3600
  private final class Kept {
    let panel: ReaderPanel
    var reading: URL
    var started = false
    var shownAt = Date()
    var chatSwitched: AnyCancellable?
    init(_ panel: ReaderPanel, reading: URL) { self.panel = panel; self.reading = reading }
  }
  /* the last shown last */
  private var pool: [Kept] = []
  /* the shown tab's reader, kept on the last paper while the library is shown, so going back to it reads nothing */
  private var showing: Kept?
  var panel: ReaderPanel? { showing?.panel }
  /* the library the reader tells of a reference's paper and an author's (ReaderLibrary.swift) */
  weak var shelf: Shelf? { didSet { for k in pool { attachLibrary(k.panel) } } }
  private func attachLibrary(_ p: ReaderPanel) {
    guard let shelf, p.reader.library == nil else { return }
    let library = ReaderLibrary(shelf: shelf, reader: p.reader)
    p.reader.library = library
    if let d = p.reader.pdf.document { library.opened(d, url: p.reader.url) }
  }
  /* Papers' sidebar card holds the reader's lists: followed from the reader's own slide, so the card slides with it */
  @Published private(set) var columnOut = false
  /* the strip brought down once its room is made and taken up before the room closes, each its own change: a delayed
     transition on the room's insertion brings the strip with the room */
  @Published private(set) var stripIn = false
  private var column: AnyCancellable?
  private var asked: AnyCancellable?
  /* the tab's own reader; else one whose tab is closed, a new one under the count, or the least lately shown */
  private func follow() {
    guard let t = current else { return }
    ReaderAsking.shared.key = t.key
    letGoUnshown()
    let k: Kept
    if let held = pool.first(where: { $0.reading == t.id }) {
      k = held
      if k.started { cameBack(k, t) }
    } else if let spare = pool.first(where: { k in !tabs.contains { $0.id == k.reading } }) ?? (pool.count < Self.kept ? nil : pool.first) {
      k = spare; switchTo(k, t)
    } else {
      k = make(t)
    }
    pool.removeAll { $0 === k }; pool.append(k); k.shownAt = Date()
    k.panel.page.leaving = false
    if showing !== k { showing = k; hookUp(k) }
    letGoClosed()
    DispatchQueue.main.async { [weak self] in self?.focus() }
  }
  /* the identifier keeps Papers' passes over the window off the reader (TableLook); started once its page is in the
     window, as Proof's window starts it */
  private func make(_ t: Tab) -> Kept {
    let p = ReaderPanel(url: t.id, hosted: true)
    p.model.headerless = Self.panes
    let k = Kept(p, reading: t.id)
    p.page.identifier = Self.reader; p.lists.identifier = Self.reader
    p.page.onWindow = { [weak self, weak k] in if let k { self?.start(k) } }
    p.onSidebar = { [weak self] on in self?.onSidebar?(on) }
    /* the reader's asking (ReaderAsk.swift) for the paper card's Chat: Ask turns the card to it; pictures kept on this Mac */
    k.chatSwitched = ChatSwitch.shared.$on.sink { [weak p] on in MainActor.assumeIsolated { p?.reader.asks = on } }
    p.model.keepPicture = ReaderAsking.keep
    p.model.ask = { ReaderAsking.shared.keys += 1; WindowActions.current?.openPage(.chat) }
    attachLibrary(p)
    return k
  }
  /* the window's hookups follow the reader shown */
  private func hookUp(_ k: Kept) {
    let p = k.panel
    column = p.model.$reveal.map { $0 > 0.5 }.removeDuplicates().sink { [weak self] out in self?.columnOut = out }
    asked = p.model.$selected.sink { ReaderAsking.shared.context = $0 }
    ReaderAsking.shared.letGo = { [weak p] in p?.model.letGoSelection() }
  }
  private func start(_ k: Kept) {
    guard !k.started else { return }
    k.started = true
    let p = k.panel
    p.look()
    p.reader.start()
    if p.sidebarShown != sidebarOut { p.sidebarShown = sidebarOut }
    if let t = tabs.first(where: { $0.id == k.reading }) { carry(p, t) }
    DispatchQueue.main.async { [weak self, weak p] in p?.look(); self?.focus() }   /* again once laid out at its size */
  }
  private func cameBack(_ k: Kept, _ t: Tab) {
    if k.panel.sidebarShown != sidebarOut { k.panel.sidebarShown = sidebarOut }
    carry(k.panel, t)
  }
  private func switchTo(_ k: Kept, _ t: Tab) {
    let p = k.panel
    if let left = tabs.first(where: { $0.id == k.reading }) {
      left.pane = p.model.pane; left.query = p.model.searching ? p.model.query : ""
    }
    if p.model.searching { p.endSearch() }
    p.model.letGoSelection()   /* what went with the last paper's Chat stays with it no more */
    p.reader.switchFile(to: t.id)
    k.reading = t.id
    let pane = t.pane.flatMap { $0 == .results ? nil : $0 } ?? Pane.remembered
    p.reader.contents.show(pane); p.model.pane = pane
    if p.sidebarShown != sidebarOut { p.sidebarShown = sidebarOut }
    carry(p, t)
  }
  /* the words to find and the citation to light that came with the tab, each run once */
  private func carry(_ p: ReaderPanel, _ t: Tab) {
    if !t.query.isEmpty { search(p, t.query); t.query = "" }
    light(p, t)
  }
  private func search(_ p: ReaderPanel, _ q: String) { p.askSearch(); p.model.query = q; p.typed(q) }
  private func letGo(_ k: Kept) {
    k.panel.close(); k.chatSwitched = nil
    pool.removeAll { $0 === k }
    if showing === k { showing = nil; column = nil; asked = nil; columnOut = false }
  }
  private func letGoClosed() { for k in pool where k !== showing && !tabs.contains(where: { $0.id == k.reading }) { letGo(k) } }
  private func letGoUnshown() {
    let now = Date()
    for k in pool where now.timeIntervalSince(k.shownAt) > Self.keptFor && !(k === showing && shown != nil) { letGo(k) }
  }
  /* a turn later: the reader puts back the file's remembered place in the turn after reading it */
  private func light(_ p: ReaderPanel, _ t: Tab) {
    guard let c = t.cite else { return }
    t.cite = nil
    DispatchQueue.main.async { [weak p] in p?.reader.showCite(c) }
  }
  /* else the papers' table, hidden under the page, keeps the keys */
  private func focus() { if let k = showing, k.started, current != nil { k.panel.reader.backToPage() } }
  private let root: URL
  private var keys: Any?
  private var unshownWatch: Timer?

  init(root: URL) {
    self.root = root
    restore()
    follow()
    stripIn = !tabs.isEmpty
    keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in self?.key(e) == true ? nil : e }
    unshownWatch = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.letGoUnshown() } }
    unshownWatch?.tolerance = 600
  }


  /* `find`: words to look for in it, and `cite`: a Chat citation to light, each run as the tab is shown (switchTo,
     start), or at once when it is the paper the reader holds already */
  func open(_ url: URL, key: String, at: Int? = nil, find: String? = nil, cite: ChatCite? = nil) {
    let u = url.standardizedFileURL
    switchMotion = (Frame.slideSeconds, true)
    withAnimation(Frame.slide) {
      if !tabs.contains(where: { $0.id == u }) { tabs.insert(Tab(id: u, key: key), at: min(at ?? tabs.count, tabs.count)) }
      if let find { tabs.first { $0.id == u }?.query = find }
      if let cite { tabs.first { $0.id == u }?.cite = cite }
      shown = u
    }
    if let k = showing, k.started, k.reading == u, let t = current { carry(k.panel, t) }   /* the tab shown already */
    keep()
    bringStrip()
  }
  private func bringStrip() {
    guard !stripIn else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + ReaderStrip.lag) { [weak self] in
      guard let self, !self.tabs.isEmpty, !self.stripIn else { return }
      withAnimation(ReaderStrip.motion) { self.stripIn = true }
    }
  }

  /* the tab after it shown, else the one before, else the library, as Safari closes a tab */
  func close(_ url: URL) {
    guard tabs.contains(where: { $0.id == url }) else { return }
    guard tabs.count == 1 else { remove(url); return }
    withAnimation(ReaderStrip.motion) { stripIn = false }
    DispatchQueue.main.asyncAfter(deadline: .now() + ReaderStrip.closeLag) { [weak self] in
      self?.remove(url)
      self?.bringStrip()   /* a paper opened meanwhile */
    }
  }
  private func remove(_ url: URL) {
    guard let i = tabs.firstIndex(where: { $0.id == url }) else { return }
    closed = Array((closed + [(tabs[i].id, tabs[i].key, i)]).suffix(20))
    withAnimation(Frame.slide) {
      tabs.remove(at: i)
      if shown == url { shown = tabs.isEmpty ? nil : tabs[min(i, tabs.count - 1)].id }
    }
    if tabs.isEmpty { letGoAll() } else { letGoClosed() }
    keep()
  }
  /* for Reopen Closed Tab (⇧⌘T, Safari's) */
  private var closed: [(id: URL, key: String, at: Int)] = []
  var canReopen: Bool { closed.contains { FileManager.default.fileExists(atPath: $0.id.path) } }
  func reopen() {
    while let last = closed.popLast() {
      guard FileManager.default.fileExists(atPath: last.id.path) else { continue }
      open(last.id, key: last.key, at: last.at)
      return
    }
  }
  func move(_ ids: [URL], before: URL?) {
    tabs = tabs.moving(ids, before: before) { $0.id }
    keep()
  }
  private func letGoAll() { for k in pool { letGo(k) } }

  func closeAll() {
    letGoAll()
    unshownWatch?.invalidate(); unshownWatch = nil
    if let k = keys { NSEvent.removeMonitor(k); keys = nil }
  }

  func step(_ by: Int) {
    let ids: [URL?] = [nil] + tabs.map(\.id)
    guard let i = ids.firstIndex(of: shown) else { return }
    show(ids[(i + by + ids.count) % ids.count])
  }

  func show(_ id: URL?) { switchMotion = (TabChip.chooseSeconds, false); withAnimation(TabChip.choose) { shown = id } }
  /* how the last change of tab moved: a paper opened slides (Frame.slide), a tab chosen is quicker (TabChip.choose) */
  private(set) var switchMotion: (seconds: Double, smooth: Bool) = (TabChip.chooseSeconds, false)

  /* the tabs' keys in Papers' window, as Safari's */
  private func key(_ e: NSEvent) -> Bool {
    guard !tabs.isEmpty, let w = e.window, w.identifier?.rawValue.hasPrefix("papers") == true || w.title == "Papers" else { return false }
    let mods = e.modifierFlags.intersection([.command, .shift, .control, .option])
    if mods == [.command], let n = e.charactersIgnoringModifiers.flatMap({ Int($0) }), (1...9).contains(n) {
      let ids: [URL?] = [nil] + tabs.map(\.id)
      show(ids[n == 9 ? ids.count - 1 : min(n - 1, ids.count - 1)])
      return true
    }
    switch (e.charactersIgnoringModifiers?.lowercased(), mods) {
    case ("w", [.command]): guard let s = shown else { return false }; close(s); return true
    case ("\t", [.control]): step(1); return true
    case ("\t", [.control, .shift]), ("\u{19}", [.control, .shift]): step(-1); return true
    case ("]", [.command, .shift]), ("}", [.command, .shift]): step(1); return true
    case ("[", [.command, .shift]), ("{", [.command, .shift]): step(-1); return true
    default: return false
    }
  }

  private var keptName: String { "readerTabs " + root.standardizedFileURL.path }
  private func keep() {
    let base = root.standardizedFileURL.path + "/"
    let rel: (URL) -> String = { $0.path.hasPrefix(base) ? String($0.path.dropFirst(base.count)) : $0.path }
    UserDefaults.standard.set(["open": tabs.map { rel($0.id) }, "keys": tabs.map(\.key), "shown": shown.map(rel) ?? ""], forKey: keptName)
  }
  private func restore() {
    guard let d = UserDefaults.standard.dictionary(forKey: keptName), let open = d["open"] as? [String], let keys = d["keys"] as? [String], open.count == keys.count else { return }
    let url: (String) -> URL = { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : self.root.appendingPathComponent($0) }
    tabs = zip(open, keys).map { (url($0).standardizedFileURL, $1) }.filter { FileManager.default.fileExists(atPath: $0.0.path) }.map { Tab(id: $0.0, key: $0.1) }
    let s = d["shown"] as? String ?? ""
    shown = s.isEmpty ? nil : tabs.first { $0.id == url(s).standardizedFileURL }?.id
  }
}

/* Notes' tab track */
struct ReaderStrip: View {
  @ObservedObject var tabs: ReaderTabs
  var library: String? = nil
  /* a round button's 28, the strip 2 round them, and Notes' 7 from the window's top and the cards */
  static let tab = Frame.button, tall = tab + 2 * Frame.stripRim, gap = Frame.stripGap
  /* the strip goes up just ahead of the room's close: waiting for it to be gone, the close looked late */
  static let lag = 0.24, closeLag = 0.08, motion = Animation.smooth(duration: 0.25)
  @Environment(Shelf.self) var shelf
  @Environment(\.appColour) private var colour
  /* the paper's tags, those pinned first in the sidebar's order, the rest by name */
  private func tagged(_ key: String) -> [TabPeek.Tag] {
    guard let tags = shelf.paper(key)?.tags else { return [] }
    let places = shelf.info.pinnedPlaces
    let rank = { (t: String) in places.firstIndex(of: t) ?? places.count }
    return tags.map { TabPeek.Tag(name: $0, color: shelf.info.color(of: $0)) }
      .sorted { rank($0.name) != rank($1.name) ? rank($0.name) < rank($1.name) : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }
  /* only Clear colours a tab */
  private func tint(_ key: String) -> TagTint? { colour == .clear ? TabPeek.colour(of: tagged(key)).map(TagTint.of) : nil }
  @State private var hovered: URL?
  @StateObject private var drag = TabDrag<URL>()
  @State private var hold = TabHold()
  @State private var overLibrary = false

  @State private var room: CGFloat = 0
  @State private var libraryWidth: CGFloat = 0

  /* as wide as it is given, for the room its tabs may scroll in; its glass round the tabs alone */
  var body: some View {
    Color.clear.frame(maxWidth: .infinity).frame(height: Self.tall)
      .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
      .overlay(alignment: .leading) { strip }
      .layoutPriority(1)
  }

  private var strip: some View {
    HStack(spacing: 0) {
      libraryTab
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { libraryWidth = $0 }
      TabScroll(count: tabs.tabs.count, room: room - libraryWidth - 4, shown: tabs.shown.flatMap { s in tabs.tabs.firstIndex { $0.id == s } },
                height: Self.tab, widest: Frame.tabMostPapers, held: hold.width, drag: drag, dragging: drag.dragging) {
        ForEach(tabs.tabs) { t in
          let i = tabs.tabs.firstIndex { $0.id == t.id } ?? 0
          let quiet: (URL?) -> Bool = { $0 != tabs.shown && $0 != hovered }
          let before: URL? = i == 0 ? nil : tabs.tabs[i - 1].id
          let title = shelf.paper(t.key)?.title ?? t.id.deletingPathExtension().lastPathComponent
          TabChip(title: title, on: t.id == tabs.shown,
                  over: t.id == hovered && t.id != tabs.shown, ruled: quiet(t.id) && (i == 0 ? tabs.shown != nil && !overLibrary : quiet(before)),
                  height: Self.tab, tint: tint(t.key), close: { hold.closing(); tabs.close(t.id) })
            .onTapGesture { TabPeek.shared.hide(); tabs.show(t.id) }
            .tabDragged(t.id, at: i, of: tabs.tabs.count, title: title, on: t.id == tabs.shown, over: t.id == hovered && t.id != tabs.shown, drag: drag) { _, _ in
              drag.settle(tabs.tabs.map(\.id)) { tabs.move($0, before: $1) }
            }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
            .accessibilityAction { tabs.show(t.id) }
            .accessibilityAction(named: "Close Tab") { tabs.close(t.id) }
            .tabMenu(at: i, of: tabs.tabs.count, shown: tabs.shown.flatMap { s in tabs.tabs.firstIndex { $0.id == s } }, show: { tabs.show(t.id) }) {
              [ids = tabs.tabs.map(\.id)] j in tabs.close(ids[j])
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
              TabPeek.shared.frames[t.id] = $0
            }
            .onHover { inside in
              guard !(inside && drag.dragging) else { return }
              withAnimation(.easeOut(duration: 0.1)) { if inside { hovered = t.id } else if hovered == t.id { hovered = nil } }
              if inside, t.id != tabs.shown { TabPeek.shared.rest(on: t.id, title: title, byline: byline(t.key), tags: tagged(t.key), dark: tabs.panel?.reader.inverted ?? false) }
              else if !inside { TabPeek.shared.left(t.id) }
            }
        }
      }
      .onChange(of: drag.dragging) { _, on in if on { hovered = nil; TabPeek.shared.hide() } }
      /* the tabs after a closed one cut into place: while they slide, a click lands where they are drawn, and the next
         close mark missed it for the slide's 0.32 s */
      .transaction(value: tabs.tabs.count) { $0.animation = nil }
      .holdingTabs($hold, count: tabs.tabs.count)
    }
    .padding(Frame.stripRim)
    .tabTrackGround()
    .onChange(of: tabs.shown, initial: true) { chosenTone() }
    .onChange(of: colour) { chosenTone() }
    /* what changes while it is away above the window changes at once, so it comes down settled */
    .transaction { if !tabs.stripIn { $0.animation = nil } }
  }

  /* in Clear the accent is the shown paper's tag colour */
  private func chosenTone() { ClearAccent.shared.move(to: tabs.current.flatMap { tint($0.key) }?.mark) }

  private func byline(_ key: String) -> String { shelf.paper(key).map(Reference.byline) ?? "" }

  private var libraryTab: some View {
    /* the list's name only while the library is shown, though the tabs after it shift at a switch: the user's decision */
    let on = tabs.shown == nil, library = on ? library : nil
    return HStack(spacing: 6) {
      Image(systemName: "books.vertical").font(.system(size: 13, weight: .medium))
      if let library { Text(library).font(.body.weight(.semibold)).lineLimit(1).fixedSize() }
    }
      .foregroundStyle(on || overLibrary ? .primary : .secondary)
      .padding(.leading, library == nil ? 0 : 12).padding(.trailing, library == nil ? 0 : 14)
      .frame(width: library == nil ? 42 : nil, height: Self.tab)
      .tabGround(on: on, over: overLibrary)
      .contentShape(Capsule())
      .zIndex(on ? 1 : 0)
      .onTapGesture { tabs.show(nil) }
      .onHover { inside in withAnimation(.easeOut(duration: 0.1)) { overLibrary = inside } }
      .help("Library")
      .accessibilityElement().accessibilityLabel("Library").accessibilityAddTraits(.isButton)
      .accessibilityAction { tabs.show(nil) }
  }
}
