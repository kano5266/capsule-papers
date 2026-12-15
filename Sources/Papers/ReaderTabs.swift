/* a paper's PDF read in a tab, in Proof's reader (ReaderPanel, hosted). The tabs share one reader, which reads the
   shown tab's PDF: a reader for each tab cost about 200 MB a paper */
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
  @Published private(set) var tabs: [Tab] = []
  /* the window's left card (Shelf.sidebar), the reader's column following it; the reader's own opening told back */
  var sidebarOut = true { didSet { if started, let p = panel, p.sidebarShown != sidebarOut { p.sidebarShown = sidebarOut } } }
  var onSidebar: ((Bool) -> Void)?
  @Published var shown: URL? {
    didSet {
      guard shown != oldValue else { return }
      panel?.page.leaving = shown == nil
      keep(); follow()
    }
  }
  var current: Tab? { tabs.first { $0.id == shown } }
  /* kept on the last paper while the library is shown, so going back to it reads nothing */
  private(set) var panel: ReaderPanel?
  /* the library the reader tells of a reference's paper and an author's (ReaderLibrary.swift) */
  weak var shelf: Shelf? { didSet { if let p = panel { attachLibrary(p) } } }
  private func attachLibrary(_ p: ReaderPanel) {
    guard let shelf, p.reader.library == nil else { return }
    let library = ReaderLibrary(shelf: shelf, reader: p.reader)
    p.reader.library = library
    if let d = p.reader.pdf.document { library.opened(d, url: p.reader.url) }
  }
  private var reading: URL?
  private var started = false
  /* Papers' sidebar card holds the reader's lists: followed from the reader's own slide, so the card slides with it */
  @Published private(set) var columnOut = false
  /* the strip brought down once its room is made and taken up before the room closes, each its own change: a delayed
     transition on the room's insertion brings the strip with the room */
  @Published private(set) var stripIn = false
  private var column: AnyCancellable?
  private var asked: AnyCancellable?
  private var chatSwitched: AnyCancellable?
  private func follow() {
    guard let t = current else { return }
    ReaderAsking.shared.key = t.key
    if panel == nil { make(t) } else if reading != t.id { switchTo(t) }
    DispatchQueue.main.async { [weak self] in self?.focus() }
  }
  /* the identifier keeps Papers' passes over the window off the reader (TableLook); started once its page is in the
     window, as Proof's window starts it */
  private func make(_ t: Tab) {
    let p = ReaderPanel(url: t.id, hosted: true)
    p.page.identifier = Self.reader; p.lists.identifier = Self.reader
    p.page.onWindow = { [weak self] in self?.start() }
    p.onSidebar = { [weak self] on in self?.onSidebar?(on) }
    column = p.model.$reveal.map { $0 > 0.5 }.removeDuplicates().sink { [weak self] out in self?.columnOut = out }
    /* the reader's asking (ReaderAsk.swift) for the paper card's Chat: Ask turns the card to it; pictures kept on this Mac */
    chatSwitched = ChatSwitch.shared.$on.sink { [weak p] on in MainActor.assumeIsolated { p?.reader.asks = on } }
    p.model.keepPicture = ReaderAsking.keep
    p.model.ask = { ReaderAsking.shared.keys += 1; WindowActions.current?.openPage(.chat) }
    asked = p.model.$selected.sink { ReaderAsking.shared.context = $0 }
    ReaderAsking.shared.letGo = { [weak p] in p?.model.letGoSelection() }
    panel = p; reading = t.id; started = false
    attachLibrary(p)
  }
  private func start() {
    guard !started, let p = panel else { return }
    started = true
    p.look()
    p.reader.start()
    if p.sidebarShown != sidebarOut { p.sidebarShown = sidebarOut }
    if let t = current, !t.query.isEmpty { search(p, t.query) }
    if let t = current { light(p, t) }
    DispatchQueue.main.async { [weak self] in self?.panel?.look(); self?.focus() }   /* again once laid out at its size */
  }
  private func switchTo(_ t: Tab) {
    guard let p = panel else { return }
    if let left = tabs.first(where: { $0.id == reading }) {
      left.pane = p.model.pane; left.query = p.model.searching ? p.model.query : ""
    }
    if p.model.searching { p.endSearch() }
    p.model.letGoSelection()   /* what went with the last paper's Chat stays with it no more */
    p.reader.switchFile(to: t.id)
    reading = t.id
    let pane = t.pane.flatMap { $0 == .results ? nil : $0 } ?? Pane.remembered
    p.reader.contents.show(pane); p.model.pane = pane
    if p.sidebarShown != sidebarOut { p.sidebarShown = sidebarOut }
    if !t.query.isEmpty { search(p, t.query) }
    light(p, t)
  }
  private func search(_ p: ReaderPanel, _ q: String) { p.askSearch(); p.model.query = q; p.typed(q) }
  /* a turn later: the reader puts back the file's remembered place in the turn after reading it */
  private func light(_ p: ReaderPanel, _ t: Tab) {
    guard let c = t.cite else { return }
    t.cite = nil
    DispatchQueue.main.async { [weak p] in p?.reader.showCite(c) }
  }
  /* else the papers' table, hidden under the page, keeps the keys */
  private func focus() { if started, current != nil { panel?.reader.backToPage() } }
  private let root: URL
  private var keys: Any?

  init(root: URL) {
    self.root = root
    restore()
    follow()
    stripIn = !tabs.isEmpty
    keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in self?.key(e) == true ? nil : e }
  }


  /* `find`: words to look for in it, and `cite`: a Chat citation to light, each run as the tab is shown (switchTo,
     start), or at once when it is the paper the reader holds already */
  func open(_ url: URL, key: String, at: Int? = nil, find: String? = nil, cite: ChatCite? = nil) {
    let u = url.standardizedFileURL
    let holding = started && reading == u
    withAnimation(Frame.slide) {
      if !tabs.contains(where: { $0.id == u }) { tabs.insert(Tab(id: u, key: key), at: min(at ?? tabs.count, tabs.count)) }
      if let find { tabs.first { $0.id == u }?.query = find }
      if let cite { tabs.first { $0.id == u }?.cite = cite }
      shown = u
    }
    if let find, holding, let p = panel { search(p, find) }
    if holding, let p = panel, let t = current { light(p, t) }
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
    if tabs.isEmpty { letGo() }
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
  private func letGo() { panel?.close(); panel = nil; reading = nil; started = false; column = nil; columnOut = false }

  func closeAll() {
    letGo()
    if let k = keys { NSEvent.removeMonitor(k); keys = nil }
  }

  func step(_ by: Int) {
    let ids: [URL?] = [nil] + tabs.map(\.id)
    guard let i = ids.firstIndex(of: shown) else { return }
    show(ids[(i + by + ids.count) % ids.count])
  }

  func show(_ id: URL?) { withAnimation(TabChip.choose) { shown = id } }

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
                  height: Self.tab, close: { hold.closing(); tabs.close(t.id) })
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
              if inside, t.id != tabs.shown { TabPeek.shared.rest(on: t.id, title: title, byline: byline(t.key), dark: tabs.panel?.reader.inverted ?? false) }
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
    /* what changes while it is away above the window changes at once, so it comes down settled */
    .transaction { if !tabs.stripIn { $0.animation = nil } }
  }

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
