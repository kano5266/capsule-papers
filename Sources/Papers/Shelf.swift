import AppKit
import Combine
import CoreServices
import SwiftUI
import QuartzCore
import CommonRules
import PapersCore

/* n tells one request from the next for the same paper */
struct ShowRequest: Equatable {
  enum Target: Equatable { case paper(String), person(String) }
  let target: Target
  let n: Int
}

/* a paper's star is kept in its .bib, a person's in library.json */
enum StarTarget {
  case papers([String]), people([Person.ID])
  var isEmpty: Bool {
    switch self { case .papers(let keys): keys.isEmpty; case .people(let ids): ids.isEmpty }
  }
}

@MainActor final class Shelf: ObservableObject {
  @Published private(set) var papers: [Paper] = []
  /* worked out as the folder is read, so a list switched or the table redrawn only picks it */
  private(set) var catalog = Catalog()
  @Published private(set) var strays: [Stray] = []
  @Published private(set) var people: [Person] = []
  @Published private(set) var trashed: [TrashItem] = []
  @Published private(set) var trashRows: [TrashRow] = []
  @Published private(set) var info = LibraryInfo()
  @Published var notice: String?
  @Published var noticeSettings = false
  @Published var newlyRetracted: [String] = []   /* papers found retracted since last seen */
  /* the library's search as shown, its words and Spotlight's hits, so a paper opened from it is searched inside (open) */
  var searched: (words: [String], inText: [String: Set<String>]) = ([], [:])
  /* the model's, not the settings', changed inside the animation: kept in the settings, it reached the window outside
     the animation and jumped */
  @Published private(set) var panel = UserDefaults.standard.object(forKey: "inspector") as? Bool ?? true
  func togglePanel() {
    withAnimation(.smooth(duration: 0.32)) { panel.toggle() }
    UserDefaults.standard.set(panel, forKey: "inspector")
  }
  /* the left card open or closed for the whole window: the library's lists or a paper's, one state */
  @Published private(set) var sidebar = UserDefaults.standard.object(forKey: "sidebar") as? Bool ?? true
  /* a paper shown: the reader opens its column, giving its lists the keys, and says so (setSidebar) */
  func toggleSidebar() {
    if tabs.current != nil, let p = tabs.panel { p.toggleContents() } else { setSidebar(!sidebar) }
  }
  func setSidebar(_ on: Bool) {
    guard on != sidebar else { return }
    withAnimation(.smooth(duration: 0.32)) { sidebar = on }
    UserDefaults.standard.set(on, forKey: "sidebar")
    tabs.sidebarOut = on
  }
  let root: URL
  let library: Library
  let tabs: ReaderTabs
  private var watcher: Watcher?
  /* not published, so the window is not drawn again for it */
  let folderChanged = PassthroughSubject<Void, Never>()

  init(root: URL) {
    self.root = root
    cacheFile = Self.cacheFile(for: root)
    library = Library(root: root)
    tabs = ReaderTabs(root: root)
    tabs.sidebarOut = sidebar
    tabs.onSidebar = { [weak self] on in self?.setSidebar(on) }
    library.emptyOld()
    watcher = Watcher(root) { [weak self] change in self?.reload(change); self?.folderChanged.send() }
    /* read on the main thread, a library of 20,000 papers held the window back 10 s */
    let first = Library(root: root), began = Date(), kept = cacheFile
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let restored = kept.flatMap { try? Data(contentsOf: $0) }.map(first.restore) ?? false
      if !restored {
        first.load { done, total in
          guard Date().timeIntervalSince(began) >= 0.5 else { return }
          DispatchQueue.main.async { [weak self] in if let self, !self.loaded { self.opening = (done, total) } }
        }
      }
      /* the bar full and the words for what is left while the rows are made: a second or two at 20,000 papers, which
         sat on "19,900 of 20,000" and read as stuck */
      let count = first.papers.count
      if Date().timeIntervalSince(began) >= 0.5 { DispatchQueue.main.async { [weak self] in if let self, !self.loaded { self.opening = (count, count); self.arranging = true } } }
      let files = first.papers.flatMap { p in p.files.map { first.folder(p.key).appendingPathComponent($0) } }
      var found = [Date?](repeating: nil, count: files.count)
      found.withUnsafeMutableBufferPointer { out in
        let base = out.baseAddress!
        DispatchQueue.concurrentPerform(iterations: files.count) { i in
          let v = try? files[i].resourceValues(forKeys: [.addedToDirectoryDateKey, .creationDateKey])
          base[i] = v?.addedToDirectoryDate ?? v?.creationDate
        }
      }
      var days: [URL: Date] = [:]
      for (u, d) in zip(files, found) { if let d { days[u] = d } }
      let known = days
      let catalog = Catalog(first.papers, info: first.info, concurrent: true) { k, f in
        known[first.folder(k).appendingPathComponent(f)].map { ZoteroItem.today($0) } ?? ""
      }
      _ = catalog.rows(sortedBy: [KeyPathComparator(\Row.added, order: .reverse)])   /* sorted here in the table's own order, newest first */
      /* the people made after the papers are shown: only People's list and a person's card ask for them */
      let memos = first.memos, starred = first.info.starredPeople ?? [], papers = first.papers
      DispatchQueue.global(qos: .userInitiated).async { [weak self] in
        let people = People.index(papers, memos: memos, starred: Set(starred)) { done, total in
          DispatchQueue.main.async { [weak self] in if let self, self.peopleComing { self.gathering = (done, total) } }
        }
        let from = (papers: Shelf.peopleSignature(papers), memos: memos, starred: starred)
        DispatchQueue.main.async { [weak self] in self?.peopleCame(people, from) }
      }
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.library.adopt(first)
        FileFacts.seed(known)
        self.prepared = catalog
        self.peopleComing = true
        self.reload(Watcher.Change())
        self.loaded = true
        self.opening = nil; self.arranging = false
        self.checkRetractions()
        guard restored else { self.keepCache(); return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
          first.verify()
          DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let before = self.library.version
            self.library.settle(first)
            self.reload(Watcher.Change())
            if self.library.version == before {   /* nothing moved: reload made nothing, and wrote nothing */
              self.writeFromPapers()
              if self.library.info != self.info { self.info = self.library.info }
            }
          }
        }
      }
    }
  }
  /* the app's own, outside the library, so never in iCloud; the system may empty it */
  private static func cacheFile(for root: URL) -> URL? {
    var folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
      .appendingPathComponent(Bundle.main.bundleIdentifier ?? "Papers").appendingPathComponent("Libraries")
    return folder.map { LibraryCache.file(for: root, in: $0) }
  }
  private let cacheFile: URL?
  private var keeping = false
  private static let cacheQueue = DispatchQueue(label: "papers.cache", qos: .utility)
  /* written a few seconds after the first change not yet kept, as the library then stands: a burst of changes is one
     write, and changes coming steadily still one every few seconds */
  private func keepCache() {
    guard let file = cacheFile, loaded, !keeping else { return }
    keeping = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
      guard let self else { return }
      self.keeping = false
      guard let make = self.library.cached() else { self.keepCache(); return }   /* still being verified */
      Shelf.cacheQueue.async {
        guard let data = make() else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
      }
    }
  }
  /// The first read, in the background: until then the window shows no papers.
  @Published private(set) var loaded = false
  /// How far the first read has got, once it has taken half a second.
  @Published private(set) var opening: (done: Int, total: Int)?
  @Published private(set) var arranging = false   /* read whole, the rows being made */

  /* the undo steps taken off the windows: the window stays, and they would write into a library no longer open */
  func close() {
    watcher = nil
    tabs.closeAll()
    for w in NSApp.windows { w.undoManager?.removeAllActions(withTarget: self) }
  }

  var undoManager: UndoManager? { NSApp.keyWindow?.undoManager ?? NSApp.mainWindow?.undoManager }

  func rename(_ name: String) {
    let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
    change("Rename Library") { $0.name = n.isEmpty || n == LibraryInfo.defaultName ? nil : n }
  }

  var writingPhrases = false
  var rules: Suggest.Rules?
  var rulesFrom: (papers: [Paper], tags: [String: LibraryInfo.Tag])?
  var offeredKept: [String: (paper: Paper, declined: Set<String>, offered: [Suggest.Suggestion])] = [:]
  var makingRules = false, rulesAgain = false
  func reload() { reload(nil) }
  /* what is made of the papers made again only when they changed: an edit comes back from the watcher a second time */
  private var madeFrom = -1
  private var peopleFrom: (papers: [String], memos: [String], starred: [String])?
  /* made on the main thread with the first read, the catalogue and the people held the window 7 s as a library of
     20,000 papers came in */
  private var prepared: Catalog?
  /// The people of the first read still being made, and how far.
  @Published private(set) var peopleComing = false
  @Published private(set) var gathering: (done: Int, total: Int)?
  private func peopleCame(_ folks: [Person], _ from: (papers: [String], memos: [String], starred: [String])) {
    peopleComing = false; gathering = nil
    peopleFrom = from
    if folks != people { people = folks; peopleByID = Dictionary(uniqueKeysWithValues: folks.map { ($0.id, $0) }) }
    if from.papers != Self.peopleSignature(library.papers) || from.memos != library.memos || from.starred != (library.info.starredPeople ?? []) { madeFrom = -1; reload(Watcher.Change()) }
  }
  nonisolated static func peopleSignature(_ papers: [Paper]) -> [String] {
    papers.map { [$0.key, $0.entry["author"] ?? "", $0.entry["editor"] ?? "", $0.year, $0.tags.joined(separator: ",")].joined(separator: "\u{1}") }
  }
  func reload(_ change: Watcher.Change?) {
    if let change, !change.everything {
      if !change.keys.isEmpty { library.load(keys: change.keys) }
      if change.info { library.loadInfo() }
      if change.people { madeFrom = -1 }
    } else {
      library.load()
    }
    FileFacts.forget(library.changed.map { library.folder($0) })
    if library.version != madeFrom || !library.changed.isEmpty { keepCache() }
    let t = library.trashed
    if t != trashed {
      trashed = t
      trashRows = Library.groups(t).map { g in
        TrashRow(item: g.item, children: g.files.isEmpty ? nil : g.files.map { TrashRow(item: $0, children: nil) })
      }
    }
    guard library.version != madeFrom else { return }
    madeFrom = library.version
    /* made before the papers are published, so the table never finds one missing */
    if let p = prepared { catalog = p; prepared = nil }
    else { catalog = Catalog(library.papers, info: library.info, reusing: catalog, changed: library.changed) { k, f in FileFacts.added(url(k, f)).map { ZoteroItem.today($0) } ?? "" } }
    if library.papers != papers { papers = library.papers }
    if library.strays != strays { strays = library.strays }
    /* the people made again only when what they are made of has changed: a star put on a paper changes none of it, and
       sorted 60,000 people */
    let memos = library.memos, starredPeople = library.info.starredPeople ?? []
    let from = peopleComing ? [] : Self.peopleSignature(library.papers)
    if !peopleComing, from != peopleFrom?.papers || memos != peopleFrom?.memos || starredPeople != peopleFrom?.starred {
      peopleFrom = (from, memos, starredPeople)
      let folks = People.index(library.papers, memos: memos, starred: Set(starredPeople))
      if folks != people { people = folks; peopleByID = Dictionary(uniqueKeysWithValues: folks.map { ($0.id, $0) }) }
    }
    if !library.verifying { writeFromPapers() }
    if library.info != info { info = library.info }
    makeRules()
  }
  /* never from records shown from the cache before the files are read: a tag taken off elsewhere would come back */
  private func writeFromPapers() {
    var kept = library.info
    let joined = kept.register(library.papers.flatMap(\.tags))
    if kept.colorNew(Set(kept.tags.keys.filter { !$0.contains("/") })) || joined { try? library.save(kept); madeFrom = library.version }
    let known = UserDefaults.standard.dictionary(forKey: "exportHashes") as? [String: String] ?? [:]
    let (now, aside) = library.writeExports(known: known)
    if now != known { UserDefaults.standard.set(now, forKey: "exportHashes") }
    if !aside.isEmpty {
      notice = aside.map { String(localized: "Your edited copy in \(Library.abbreviate($0.deletingLastPathComponent())) was saved as \($0.lastPathComponent).") }
        .joined(separator: "\n\n")
    }
    writePhrases()
  }

  /* ---------- undo (⌘Z) ---------- the library's file only when the action changed it, so undoing a tag on a paper
     does not put back what library.json said before (a blue dot since cleared, a doubt since recorded) */

  @discardableResult func undoable<T>(_ name: LocalizedStringResource, _ keys: [String], _ body: () -> T) -> T {
    let before = keys.compactMap { library.paper($0) }, info = library.info
    let result = body()
    let changed = library.info != info
    remember(name, write: before, changed ? info : nil, then: keys.compactMap { library.paper($0) }, changed ? library.info : nil)
    return result
  }
  func remember(_ name: LocalizedStringResource, write papers: [Paper], _ info: LibraryInfo?, then redo: [Paper], _ redoInfo: LibraryInfo?) {
    guard let um = undoManager else { return }
    um.registerUndo(withTarget: self) { s in
      s.write(papers.filter { FileManager.default.fileExists(atPath: s.library.folder($0.key).path) })
      if let info, s.library.info != info { s.write(info) }
      s.reload()
      s.remember(name, write: redo, redoInfo, then: papers, info)
    }
    um.setActionName(String(localized: name))
  }

  /* a write that fails is said: an iCloud file put away or locked, a full disk */
  func write(_ papers: [Paper]) {
    for p in papers {
      do { try library.save(p) } catch { notice = String(localized: "\(p.key) could not be saved: \(error.localizedDescription)"); return }
    }
  }
  func write(_ info: LibraryInfo) {
    do { try library.save(info) } catch { notice = String(localized: "The library's settings could not be saved: \(error.localizedDescription)") }
  }
  func edit(_ name: LocalizedStringResource, _ papers: [Paper], _ change: (inout Paper) -> Void) {
    undoable(name, papers.map(\.key)) {
      write(papers.map { var p = $0; change(&p); return p })
      reload()
    }
  }

  func change(_ name: LocalizedStringResource = "Change Tag", _ edit: (inout LibraryInfo) -> Void) {
    undoable(name, []) {
      var i = library.info
      edit(&i)
      write(i)
      reload()
    }
  }
  func paper(_ key: String) -> Paper? { catalog.byKey[key] }
  /// Moves with the library's papers, strays and file: what a window makes of them is made again only then.
  var libraryVersion: Int { library.version }
  private var peopleByID: [String: Person] = [:]
  func person(_ id: String) -> Person? { peopleByID[id] }
  func folder(_ key: String) -> URL { library.folder(key) }
  func url(_ key: String, _ file: String) -> URL { library.folder(key).appendingPathComponent(file) }

  @Published private(set) var showRequest: ShowRequest?
  func select(_ key: String) { show(.paper(key)) }
  func show(_ target: ShowRequest.Target) { showRequest = ShowRequest(target: target, n: (showRequest?.n ?? 0) + 1) }
  /* files or a link dropped on the list added at once with no sheet, as Zotero's; no tags are given */
  @Published var adding: (done: Int, total: Int)?
  @Published var copying: (done: Int, total: Int)?
  @Published var report: String?
  func say(_ s: String) {
    report = s
    Task { try? await Task.sleep(for: .seconds(3)); if report == s { report = nil } }
  }
  @Published var finding: (done: Int, total: Int)?
  /* in the table's order */
  @Published var chosen: [String] = []
  @Published var chosenPeople: [Person.ID] = []
  /* what ⇧⌘L stars */
  var chosenStars: StarTarget { chosenPeople.isEmpty ? .papers(chosen) : .people(chosenPeople) }
  /* what Move to Trash takes */
  var chosenItems: [(key: String, file: String?)] = []
  /* in the table's order: what Copy and Copy Path take */
  var chosenRows: [(key: String, file: String?)] = []

  func copy(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
  }
}

final class Watcher {
  struct Change { var keys = Set<String>(), info = false, people = false, everything = false }
  private var stream: FSEventStreamRef?
  private let action: @MainActor (Change) -> Void
  private let root: String
  private var gathered = Change(), pending = false

  init(_ url: URL, action: @escaping @MainActor (Change) -> Void) {
    self.action = action
    root = url.standardizedFileURL.path
    var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
    let callback: FSEventStreamCallback = { _, info, n, paths, flags, _ in
      guard let info else { return }
      /* only what changes a paper: opening a PDF writes its last-used date into its extended attributes, the system's
         for any document opened */
      let matters = FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRemoved | kFSEventStreamEventFlagItemRenamed |
                                            kFSEventStreamEventFlagItemModified)
      let whole = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged |
                                          kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped)
      let me = Unmanaged<Watcher>.fromOpaque(info).takeUnretainedValue()
      let all = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []
      var c = Change()
      for i in 0..<n {
        if flags[i] & whole != 0 { c.everything = true; continue }
        guard flags[i] & matters != 0, i < all.count else { continue }
        let path = (all[i] as NSString).standardizingPath
        guard path.hasPrefix(me.root + "/") else { if path == me.root { c.everything = true }; continue }
        let first = String(path.dropFirst(me.root.count + 1).split(separator: "/").first ?? "")
        if first == LibraryInfo.name { c.info = true }
        else if first == People.folder { c.people = true }
        else if first == ".trash" || first.hasPrefix(".") { continue }   /* the Trash is read at every change anyway */
        else if path.dropFirst(me.root.count + 1).contains("/") || !first.contains(".") { c.keys.insert(first) }   /* a paper's folder, or a file in it */
      }
      guard c.everything || c.info || c.people || !c.keys.isEmpty else { return }
      MainActor.assumeIsolated { me.gather(c) }
    }
    stream = FSEventStreamCreate(nil, callback, &ctx, [url.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.4,
                                 FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagUseCFTypes))
    if let stream { FSEventStreamSetDispatchQueue(stream, .main); FSEventStreamStart(stream) }
  }
  /* changes come in bursts (a save is a write and a rename): gathered, and read a moment after */
  @MainActor private func gather(_ c: Change) {
    gathered.keys.formUnion(c.keys); gathered.info = gathered.info || c.info
    gathered.people = gathered.people || c.people; gathered.everything = gathered.everything || c.everything
    guard !pending else { return }
    pending = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
      MainActor.assumeIsolated {
        guard let self else { return }
        let c = self.gathered; self.gathered = Change(); self.pending = false
        self.action(c)
      }
    }
  }

  deinit {
    if let stream { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) }
  }
}
