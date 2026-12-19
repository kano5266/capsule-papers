import AppKit
import Combine
import CoreServices
import SwiftUI
import QuartzCore
import CommonRules
import PapersCore

/* n tells one request from the next for the same paper */
struct ShowRequest: Equatable {
  enum Target: Equatable { case papers([String], in: Place? = nil), person(String) }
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

@MainActor @Observable final class Shelf {
  private(set) var papers: [Paper] = []
  /* worked out as the folder is read, so a list switched or the table redrawn only picks it */
  /* changed in place for the papers a change names: observed through papersVersion, which moves with every change to it */
  @ObservationIgnored private var catalogStore = Catalog()
  var catalog: Catalog { _ = papersVersion; return catalogStore }
  private(set) var strays: [Stray] = []
  private(set) var people: [Person] = [] { didSet { peopleVersion += 1; onPeople?() } }
  /// Moves with each change of the people, for what is made of them (the reader's first-page authors).
  @ObservationIgnored private(set) var peopleVersion = 0
  @ObservationIgnored var onPeople: (() -> Void)?
  private(set) var trashed: [TrashItem] = []
  private(set) var trashRows: [TrashRow] = []
  private(set) var info = LibraryInfo()
  var newlyRetracted: [String] = []   /* papers found retracted since last seen */
  /* the library's search as shown, its words and Spotlight's hits, so a paper opened from it is searched inside (open) */
  var searched: (words: [String], inText: [String: Set<String>]) = ([], [:])
  /* the model's, not the settings', changed inside the animation: kept in the settings, it reached the window outside
     the animation and jumped */
  private(set) var panel = UserDefaults.standard.object(forKey: "inspector") as? Bool ?? true
  func togglePanel() {
    withAnimation(.smooth(duration: 0.32)) { panel.toggle() }
    UserDefaults.standard.set(panel, forKey: "inspector")
  }
  /* the sidebar's empty chip open, a new tag's name typed in it */
  var namingTag = false
  /* the left card open or closed for the whole window: the library's lists or a paper's, one state */
  private(set) var sidebar = UserDefaults.standard.object(forKey: "sidebar") as? Bool ?? true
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
  /* every read of the library's folders made off the main thread goes through it, in order */
  private let worker: LibraryWorker
  let tabs: ReaderTabs
  @ObservationIgnored private var watcher: Watcher?
  let bibliographies: Bibliographies
  let citing: NotesCiting
  /* not published, so the window is not drawn again for it */
  let folderChanged = PassthroughSubject<Void, Never>()

  init(root: URL) {
    self.root = root
    cacheFile = Self.cacheFile(for: root)
    library = Library(root: root)
    worker = LibraryWorker(root: root)
    tabs = ReaderTabs(root: root)
    bibliographies = Bibliographies(library: library, notices: notices)
    citing = NotesCiting(library: root, cache: cacheFile.map { $0.deletingPathExtension().appendingPathExtension("notes.json") })
    tabs.sidebarOut = sidebar
    tabs.onSidebar = { [weak self] on in self?.setSidebar(on) }
    tabs.shelf = self
    worker.run { Library(root: root).emptyOld() }   /* it reads only the Trash */
    citing.start()
    watcher = Watcher(root) { [weak self] change, last in self?.fetch(change, events: last) { self?.folderChanged.send() } }
    volume = Watcher.volume(of: root)
    /* read on the main thread, a library of 20,000 papers held the window back 10 s */
    let first = Library(root: root), began = Date(), kept = cacheFile
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let launchEvents = FSEventsGetCurrentEventId()   /* a whole read from here holds every change before */
      let restored = kept.flatMap { k in (try? Data(contentsOf: k)).map { first.restore($0, log: try? Data(contentsOf: LibraryCache.log(for: k))) } } ?? false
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
        self.worker.adopt(first)
        FileFacts.seed(known)
        self.prepared = catalog
        self.peopleComing = true
        self.made(LibraryChange())
        self.loaded = true
        let all = self.library.papers, venues = self.venueNames
        DispatchQueue.global(qos: .utility).async { Search.prepare(all) { [$0.venueShown(own: venues)] } }
        self.opening = nil; self.arranging = false
        self.checkRetractions()
        let volume = self.volume, root = self.root
        guard restored else { self.eventsTaken = launchEvents; self.wholeChecked = Date(); self.keepCache(nil); return }
        self.worker.run { [weak self] in
          let checkedFrom = FSEventsGetCurrentEventId()
          /* the folders the watcher's history names since the cache was kept read again, the rest as the cache has
             them; every folder checked by its date when the history cannot be had: no record of it, another volume's
             events, an id ahead of the volume's, a rescan asked for, the history not done in time, or the last whole
             check over a day ago (whether macOS reports history it has let go is not documented) */
          var why = ""
          let changed: LibraryChange? = first.cacheEvents.flatMap { e in
            guard e.volume == volume else { why = "another volume's events"; return nil }
            guard e.id <= checkedFrom else { why = "an event id ahead of the volume's"; return nil }
            guard let d = e.checked, Date().timeIntervalSince(d) < 86400 else { why = "the last whole check over a day ago"; return nil }
            let c = Watcher.history(root, since: e.id)
            if c == nil { why = "the history not done in time" } else if c!.everything { why = "a rescan asked for" }
            return c
          }
          if first.cacheEvents == nil { why = "no events kept with the cache" }
          let wholeCheck = changed.map { $0.everything } ?? true
          if !wholeCheck, let changed {
            FileWork.time("read.since", changed.keys.count) { first.verify(keys: changed.keys) }
            if FileWork.on { FileHandle.standardError.write("launch since: \(changed.keys.sorted().joined(separator: ","))\n".data(using: .utf8)!) }
          } else {
            FileWork.time("read.verify", first.papers.count) { first.verify() }
            if FileWork.on { FileHandle.standardError.write("launch whole check: \(why)\n".data(using: .utf8)!) }
          }
          /* the worker's own copy goes on changing on its queue: the main thread settles from a copy of it as verified */
          let checked = Library(root: first.root); checked.adopt(first, keepChanged: true)
          DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let before = self.library.version
            self.library.settle(checked)
            self.eventsTaken = max(self.eventsTaken, checkedFrom)
            self.wholeChecked = wholeCheck ? Date() : first.cacheEvents?.checked
            self.made(LibraryChange(keys: self.library.changed))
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
  @ObservationIgnored private var keeping = false
  /* the last of the watcher's events whose change the library holds, and the volume's event database: kept with the
     cache, so the next launch reads only what changed after (Watcher.history) */
  @ObservationIgnored private var eventsTaken: UInt64 = 0
  @ObservationIgnored private var volume: String?
  /* when every folder was last checked by its date: once a day at least, whatever the history says */
  @ObservationIgnored private var wholeChecked: Date?
  private var cacheEvents: LibraryCache.Events? { volume.flatMap { v in eventsTaken > 0 ? LibraryCache.Events(id: eventsTaken, volume: v, checked: wholeChecked) : nil } }
  /* what is to be kept next: the folders changed since, or the whole (nil) */
  @ObservationIgnored private var cacheKeys: Set<String>? = []
  /* the file's size and its log's, as last written: the file is made whole again once the log is a quarter of it */
  @ObservationIgnored private var cacheSizes = (file: 0, log: 0)
  private static let cacheQueue = DispatchQueue(label: "papers.cache", qos: .utility)
  /* written a few seconds after the first change not yet kept, as the library then stands: a burst of changes is one
     write, and changes coming steadily still one every few seconds. The folders changed are added to the file's log, a
     line each; the whole file only when the log has grown to a quarter of it, or no file is known */
  private func keepCache(_ keys: Set<String>?) {
    if let keys, cacheKeys != nil { cacheKeys!.formUnion(keys) } else { cacheKeys = nil }
    guard let file = cacheFile, loaded, !keeping else { return }
    keeping = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
      guard let self else { return }
      self.keeping = false
      guard !self.library.verifying else { self.keepCache([]); return }
      let keys = self.cacheKeys
      let log = LibraryCache.log(for: file)
      if self.cacheSizes.file == 0 {   /* the file read at launch: its size and its log's as they are on disk */
        func size(_ u: URL) -> Int { (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0 }
        self.cacheSizes = (size(file), size(log))
      }
      let whole = keys == nil || self.cacheSizes.log > self.cacheSizes.file / 4
      if !whole, let keys, keys.isEmpty { return }
      if !whole, let keys, let make = self.library.cachedLines(keys, events: self.cacheEvents) {
        self.cacheKeys = []
        Shelf.cacheQueue.async { [weak self] in
          let data = FileWork.time("cache.lines", keys.count, make)
          if !FileManager.default.fileExists(atPath: log.path) { FileManager.default.createFile(atPath: log.path, contents: nil) }
          guard let h = try? FileHandle(forWritingTo: log) else { return }
          FileWork.time("cache.append", data.count / 1024) { _ = try? h.seekToEnd(); try? h.write(contentsOf: data); try? h.close() }
          DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.cacheSizes.log += data.count } }
        }
        return
      }
      guard let make = self.library.cached(events: self.cacheEvents) else { return }
      self.cacheKeys = []
      Shelf.cacheQueue.async { [weak self] in
        guard let data = FileWork.time("cache.make", 0, make) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: log)   /* first: its lines belong to the making being replaced */
        FileWork.time("cache.write", data.count / 1024) { try? data.write(to: file, options: .atomic) }
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.cacheSizes = (data.count, 0) } }
      }
    }
  }
  /// The first read, in the background: until then the window shows no papers.
  private(set) var loaded = false
  /// How far the first read has got, once it has taken half a second.
  private(set) var opening: (done: Int, total: Int)?
  private(set) var arranging = false   /* read whole, the rows being made */

  /* the undo steps taken off the windows: the window stays, and they would write into a library no longer open */
  func close() {
    watcher = nil
    bibliographies.close()
    tabs.closeAll()
    for w in NSApp.windows { w.undoManager?.removeAllActions(withTarget: self) }
  }

  var undoManager: UndoManager? {
    /* the library window's, not the key or main window's: an agent or the papers command acts with Papers in the
       background, where there is neither */
    return LibraryWindow.shown?.undoManager ?? NSApp.keyWindow?.undoManager
  }

  func rename(_ name: String) {
    let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
    change("Rename Library") { $0.name = n.isEmpty || n == LibraryInfo.defaultName ? nil : n }
  }

  @ObservationIgnored var writingPhrases = false
  var rules: Suggest.Rules?
  @ObservationIgnored var rulesFrom: (papers: [String: String], tags: [String], words: [String: Suggest.Words])?
  @ObservationIgnored var rulesAsked = 0
  @ObservationIgnored var offeredKept: [String: (paper: Paper, declined: Set<String>, offered: [Suggest.Suggestion])] = [:]
  @ObservationIgnored var makingRules = false
  @ObservationIgnored var rulesAgain = false
  /// After a write of the window's own: the folders it wrote read again, not the library whole, and what it changed
  /// here for the worker to write made again from as it stands. Nothing written, nothing read.
  func reload() {
    let written = library.takeWritten(), staged = library.takeStaged()
    if !written.keys.isEmpty { FileWork.time("read.keys", written.keys.count) { library.load(keys: written.keys) } }
    if written.info { FileWork.time("read.info") { library.loadInfo() } }
    var change = written
    change.formUnion(staged)
    made(change)
  }
  /* a write over many files made on the worker against its copy of the library; the folders it wrote taken here, then
     `then` given what it returned */
  func onWorker<T>(_ keys: Set<String>?, _ work: @escaping (Library) throws -> T, then: @escaping @MainActor (Result<T, Error>) -> Void) {
    let began = Date()
    worker.perform(keys, stamp: library.stamp, work) { result, r in
      let box = Handed((result, r))
      FileWork.say("write.many", Date().timeIntervalSince(began) * 1000, r.count, main: false)
      DispatchQueue.main.async { [weak self] in
        MainActor.assumeIsolated {
          guard let self else { return }
          let (result, r) = box.value
          self.made(self.library.take(r))
          then(result)
        }
      }
    }
  }
  /// Returns once the worker has written what was sent to it: as the app quits.
  func settleWrites() { worker.drain() }
  /// The library for a write still made on the main thread, once the worker has written what was sent to it before.
  var writing: Library { worker.drain(); return library }
  /// The folder read whole, whatever was written: for what came in from elsewhere.
  func reloadAll() { fetch(.all) }
  /* what is made of the papers made again only when they changed: an edit comes back from the watcher a second time */
  @ObservationIgnored private var madeFrom = -1
  @ObservationIgnored private var peopleFrom: (papers: [String: String], memos: [String], starred: [String])?
  /* made on the main thread with the first read, the catalogue and the people held the window 7 s as a library of
     20,000 papers came in */
  @ObservationIgnored private var prepared: Catalog?
  /// The people of the first read still being made, and how far.
  private(set) var peopleComing = false
  private(set) var gathering: (done: Int, total: Int)?
  private func peopleCame(_ folks: [Person], _ from: (papers: [String: String], memos: [String], starred: [String])) {
    peopleComing = false; gathering = nil
    peopleFrom = from
    if folks != people { people = folks; peopleByID = Dictionary(uniqueKeysWithValues: folks.map { ($0.id, $0) }) }
    if from.papers != Self.peopleSignature(library.papers) || from.memos != library.memos || from.starred != (library.info.starredPeople ?? []) {
      peopleFrom = nil   /* made whole again: what they were made of is not known paper by paper */
      made(LibraryChange(people: true))
    }
  }
  /* what a paper's people are made of, by its key */
  nonisolated static func peopleSignature(_ papers: [Paper]) -> [String: String] {
    Dictionary(papers.map { ($0.key, peopleSignature($0)) }, uniquingKeysWith: { a, _ in a })
  }
  nonisolated static func peopleSignature(_ p: Paper) -> String {
    [p.entry["author"] ?? "", p.entry["editor"] ?? "", p.year, p.tags.joined(separator: ",")].joined(separator: "\u{1}")
  }
  /// Moves each time the catalog is made again: what the window shows is worked out again from it.
  private(set) var papersVersion = 0
  /// What the catalog was last made again for: the table draws again only these papers, or all on screen when whole.
  @ObservationIgnored private(set) var papersMoved = (version: 0, keys: Set<String>(), whole: true)
  /// What `given` names read here at once, as after a write of the window's own; the whole folder read on the worker.
  func reload(_ given: LibraryChange) {
    guard !given.everything else { return fetch(given) }
    if !given.keys.isEmpty { FileWork.time("read.keys", given.keys.count) { library.load(keys: given.keys) } }
    if given.info { FileWork.time("read.info") { library.loadInfo() } }
    made(given)
  }
  /* read on the worker and taken in here: what the watcher reports, and the whole folder. A report of a write made here
     comes back as the folder already read, and changes nothing */
  /* `events`: the last of the watcher's events the change is from, taken as held once the read is in */
  private func fetch(_ change: LibraryChange, events: UInt64 = 0, then: (@MainActor () -> Void)? = nil) {
    worker.read(change, known: library.known(whole: change.everything)) { r in
      FileWork.say(change.everything ? "read.whole" : "read.worker", r.took * 1000, r.count, main: false)
      DispatchQueue.main.async { [weak self] in
        MainActor.assumeIsolated {
          guard let self else { return }
          self.made(FileWork.time("take", r.count) { self.library.take(r) })
          self.eventsTaken = max(self.eventsTaken, events)
          then?()
        }
      }
    }
  }
  /* what is made of the papers, made again for `change` once the library has read it */
  private func made(_ change: LibraryChange) {
    /* what this writes (the library's file) is in memory already, and not left for the next reload */
    defer { _ = library.takeWritten() }
    if change.everything { FileFacts.forget() } else { FileFacts.forget(change.keys.map { library.folder($0) }) }
    if !change.keys.isEmpty || change.everything { keepCache(change.everything ? nil : change.keys) }
    let t = library.trashed
    if t != trashed {
      trashed = t
      trashRows = Library.groups(t).map { g in
        TrashRow(item: g.item, children: g.files.isEmpty ? nil : g.files.map { TrashRow(item: $0, children: nil) })
      }
    }
    guard library.version != madeFrom || change.people else { return }
    madeFrom = library.version
    /* the papers read again by name; nil when the folder was read whole */
    let readKeys: Set<String>? = change.everything ? nil : change.keys
    /* made before the papers are published, so the table never finds one missing */
    let before = catalogStore
    /* the papers read again as they were, before the catalog takes them */
    let was = Dictionary(uniqueKeysWithValues: (readKeys ?? []).compactMap { k in before.byKey[k].map { (k, $0) } })
    let fileDay = { (k: String, f: String) in FileFacts.added(self.url(k, f)).map { ZoteroItem.today($0) } ?? "" }
    if let p = prepared { catalogStore = p; prepared = nil; catalogMade(nil) }
    else if !change.everything, change.keys.isEmpty, before.fits(library.info), before.byKey.count == library.papers.count {}
    else if !change.everything, before.update(library.papers, info: library.info, changed: change.keys, paper: library.paper, fileDay: fileDay) { catalogMade(change.keys) }
    else { catalogStore = Catalog(library.papers, info: library.info, reusing: before, fileDay: fileDay); catalogMade(nil) }
    if library.papers != papers { papers = library.papers }
    if library.strays != strays { strays = library.strays }
    /* the people made again only when what they are made of has changed: a star put on a paper changes none of it, and
       sorted 60,000 people */
    let memos = library.memos, starredPeople = library.info.starredPeople ?? []
    FileWork.time("made.people") {
      guard !peopleComing else { return }
      if let keys = readKeys, var from = peopleFrom {
        /* only the people the changed papers name, before or after, and those whose star or memo changed, made again */
        let moved = Set(keys.filter { k in was[k].map(Self.peopleSignature) != library.paper(k).map(Self.peopleSignature) })
        let also = Set(starredPeople).symmetricDifference(from.starred).union(People.memoChanged(from.memos, memos))
        guard !moved.isEmpty || !also.isEmpty else { return }
        let r = People.updated(people, byID: peopleByID, changed: moved, was: was, paper: library.paper, memos: memos, starred: Set(starredPeople), also: also)
        for k in moved { from.papers[k] = library.paper(k).map(Self.peopleSignature) }
        from.memos = memos; from.starred = starredPeople
        peopleFrom = from
        people = r.people
        for p in r.made { peopleByID[p.id] = p }
        for id in r.gone { peopleByID[id] = nil }
        return
      }
      let sig = Self.peopleSignature(library.papers)
      guard sig != peopleFrom?.papers || memos != peopleFrom?.memos || starredPeople != peopleFrom?.starred else { return }
      peopleFrom = (sig, memos, starredPeople)
      let folks = People.index(library.papers, memos: memos, starred: Set(starredPeople))
      if folks != people { people = folks; peopleByID = Dictionary(uniqueKeysWithValues: folks.map { ($0.id, $0) }) }
    }
    if !library.verifying {
      /* the tags of the papers read again, as they were and as they are: what of the library's tags they touch */
      writeFromPapers(touching: readKeys.map { keys in Set(keys.flatMap { k in (was[k]?.tags ?? []) + (library.paper(k)?.tags ?? []) }.flatMap(TagName.paths)) },
                      now: readKeys.map { keys in keys.flatMap { library.paper($0)?.tags ?? [] } })
    }
    if library.info != info { info = library.info }
    makeRules(changed: readKeys)
  }
  /* never from records shown from the cache before the files are read: a tag taken off elsewhere would come back */
  /* `touching`: the tags of the only papers that changed, as they were and are; `now`, as they are; nil, any may have */
  private func writeFromPapers(touching: Set<String>? = nil, now: [String]? = nil) {
    var kept = library.info
    let joined = kept.register(now ?? library.papers.flatMap(\.tags))
    if kept.colorNew(Set(kept.tags.keys.filter { !$0.contains("/") })) || joined { write(kept); madeFrom = library.version }
    bibliographies.write(touching: touching)
    if touching.map({ !$0.isEmpty }) ?? true { writePhrases(only: touching) }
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
  /* as undoable, for a write made on the worker: what was before taken now, what is after once its answer is in */
  func undoableOnWorker(_ name: LocalizedStringResource, _ keys: [String], _ work: @escaping (Library) throws -> Void,
                        failed: @escaping @MainActor (Error) -> Void = { _ in }) {
    let before = keys.compactMap { library.paper($0) }, info = library.info
    onWorker(nil, work) { [weak self] result in
      guard let self else { return }
      if case .failure(let e) = result { failed(e) }
      let changed = self.library.info != info
      self.remember(name, write: before, changed ? info : nil, then: keys.compactMap { self.library.paper($0) }, changed ? self.library.info : nil)
    }
  }
  /// `work` made on the worker, awaited.
  func onWorker<T>(_ keys: Set<String>?, _ work: @escaping (Library) throws -> T) async -> Result<T, Error> {
    await withCheckedContinuation { c in
      let reply = Handed(c)
      onWorker(keys, work) { r in reply.value.resume(returning: r) }
    }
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

  /* changed here at once and written on the worker, each change put on the record as its file holds it then; a write
     that fails is said, and the record shown as the file holds it: an iCloud file put away or locked, a full disk */
  func write(_ papers: [Paper]) {
    var edits: [Library.Edit] = []
    for p in papers {
      if let base = library.stage(p) { edits.append(Library.Edit(key: p.key, base: base, mine: p.entry)); continue }
      onWorker([p.key], { library in try library.save(p) }) { [weak self] result in
        if case .failure(let error) = result { self?.notices.fail(String(localized: "Couldn’t save changes"), [String(localized: "\(p.key) could not be saved: \(error.localizedDescription)")]) }
      }
    }
    send(edits, info: nil)
  }
  func write(_ info: LibraryInfo) {
    library.stage(info)
    send([], info: info)
  }
  private func send(_ edits: [Library.Edit], info: LibraryInfo?) {
    guard !edits.isEmpty || info != nil else { return }
    worker.write(edits, info: info, stamp: library.stamp) { r, failed in
      FileWork.say(info == nil ? "write.papers" : edits.isEmpty ? "write.info" : "write.both", r.took * 1000, r.count, main: false)
      DispatchQueue.main.async { [weak self] in
        MainActor.assumeIsolated {
          guard let self else { return }
          if !failed.isEmpty {
            self.notices.fail(String(localized: "Couldn’t save changes"), failed.sorted(by: { $0.key < $1.key }).map { key, error in
              key == LibraryInfo.name ? String(localized: "The library's settings could not be saved: \(error.localizedDescription)")
                : String(localized: "\(key) could not be saved: \(error.localizedDescription)")
            })
          }
          let change = self.library.take(r)
          if !change.isEmpty { self.made(change) }
        }
      }
    }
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
  private func catalogMade(_ keys: Set<String>?) { papersVersion += 1; papersMoved = (papersVersion, keys ?? [], keys == nil) }
  private var peopleByID: [String: Person] = [:]
  func person(_ id: String) -> Person? { peopleByID[id] }
  func folder(_ key: String) -> URL { library.folder(key) }
  func url(_ key: String, _ file: String) -> URL { library.folder(key).appendingPathComponent(file) }

  private(set) var showRequest: ShowRequest?
  func select(_ key: String) { show(.papers([key])) }
  func show(_ target: ShowRequest.Target) { showRequest = ShowRequest(target: target, n: (showRequest?.n ?? 0) + 1) }
  /* the window's capsule: the library's work under way and what it came to (Notices.swift) */
  @ObservationIgnored let notices = Notices()
  @ObservationIgnored let addingQueue = AddingQueue()
  @ObservationIgnored var findingPDFs = false
  /* in the table's order */
  var chosen: [String] = []
  var chosenPeople: [Person.ID] = []
  /* what ⇧⌘L stars */
  var chosenStars: StarTarget { chosenPeople.isEmpty ? .papers(chosen) : .people(chosenPeople) }
  /* what Move to Trash takes */
  var chosenItems: [(key: String, file: String?)] = []
  /* in the table's order: what Copy and Copy Path take */
  var chosenRows: [(key: String, file: String?)] = []
  /* a command run on the papers an agent names, in place of the chosen ones; the table's selection is left as it is,
     since these follow the table and never lead it */
  func acting(on keys: [String], _ run: () -> Void) {
    let kept = (chosen, chosenPeople, chosenItems, chosenRows)
    chosen = keys; chosenPeople = []; chosenItems = keys.map { ($0, nil) }; chosenRows = keys.map { ($0, nil) }
    run()
    (chosen, chosenPeople, chosenItems, chosenRows) = kept
  }

  func copy(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
  }
}

final class Watcher {
  private var stream: FSEventStreamRef?
  private let action: @MainActor (LibraryChange, UInt64) -> Void
  private let roots: [String]
  private var gathered = LibraryChange(), last: UInt64 = 0, pending = false

  /* only what changes a paper: opening a PDF writes its last-used date into its extended attributes, the system's for
     any document opened */
  private static let matters = FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRemoved |
                                                       kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemModified)
  private static let whole = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged |
                                                     kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped |
                                                     kFSEventStreamEventFlagEventIdsWrapped)
  /* what events on `paths` change in the library at `root` */
  /* the root as given and as the file system resolves it: an item gone is reported by its resolved path (/private/var
     for /var), others by the path the stream was opened with */
  private static func roots(_ url: URL) -> [String] {
    let given = url.standardizedFileURL.path
    let real = realpath(given, nil).map { p in defer { free(p) }; return String(cString: p) } ?? given
    return real == given ? [given] : [given, real]
  }
  private static func change(_ n: Int, _ paths: UnsafeMutableRawPointer, _ flags: UnsafePointer<FSEventStreamEventFlags>, roots: [String]) -> LibraryChange {
    let all = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []
    var c = LibraryChange()
    for i in 0..<n {
      if flags[i] & whole != 0 { c.everything = true; continue }
      guard flags[i] & matters != 0, i < all.count else { continue }
      let path = (all[i] as NSString).standardizingPath
      guard let root = roots.first(where: { path.hasPrefix($0 + "/") }) else { if roots.contains(path) { c.everything = true }; continue }
      let first = String(path.dropFirst(root.count + 1).split(separator: "/").first ?? "")
      if first == LibraryInfo.name { c.info = true }
      else if first == People.folder { c.people = true }
      else if first == ".trash" || first.hasPrefix(".") { continue }   /* the Trash is read at every change anyway */
      else if path.dropFirst(root.count + 1).contains("/") || !first.contains(".") { c.keys.insert(first) }   /* a paper's folder, or a file in it */
    }
    return c
  }

  init(_ url: URL, action: @escaping @MainActor (LibraryChange, UInt64) -> Void) {
    self.action = action
    roots = Watcher.roots(url)
    var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
    let callback: FSEventStreamCallback = { _, info, n, paths, flags, ids in
      guard let info else { return }
      let me = Unmanaged<Watcher>.fromOpaque(info).takeUnretainedValue()
      let c = Watcher.change(n, paths, flags, roots: me.roots)
      let last = n > 0 ? ids[n - 1] : 0
      guard c.everything || c.info || c.people || !c.keys.isEmpty else { return }
      MainActor.assumeIsolated { me.gather(c, last) }
    }
    stream = FSEventStreamCreate(nil, callback, &ctx, [url.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.4,
                                 FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagUseCFTypes))
    if let stream { FSEventStreamSetDispatchQueue(stream, .main); FSEventStreamStart(stream) }
  }

  /// What changed in the library at `url` since the event `since`, from the volume's record of its events: nil when the
  /// record is not read to its end within `seconds`. A rescan asked for comes back as everything.
  nonisolated static func history(_ url: URL, since: UInt64, seconds: Double = 5) -> LibraryChange? {
    final class Found: @unchecked Sendable { var change = LibraryChange(); let done = DispatchSemaphore(value: 0); let roots: [String]; init(_ r: [String]) { roots = r } }
    let found = Found(Watcher.roots(url))
    var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(found).toOpaque(), retain: nil, release: nil, copyDescription: nil)
    let callback: FSEventStreamCallback = { _, info, n, paths, flags, _ in
      guard let info else { return }
      let f = Unmanaged<Found>.fromOpaque(info).takeUnretainedValue()
      f.change.formUnion(Watcher.change(n, paths, flags, roots: f.roots))
      if (0..<n).contains(where: { flags[$0] & FSEventStreamEventFlags(kFSEventStreamEventFlagHistoryDone) != 0 }) { f.done.signal() }
    }
    guard let s = FSEventStreamCreate(nil, callback, &ctx, [url.path] as CFArray, since, 0.05,
                                      FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagUseCFTypes))
    else { return nil }
    let q = DispatchQueue(label: "papers.history")
    FSEventStreamSetDispatchQueue(s, q); FSEventStreamStart(s)
    let done = found.done.wait(timeout: .now() + seconds) == .success
    FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s)
    return done ? q.sync { found.change } : nil
  }
  /// The id of the record of events kept for the volume `url` is on: event ids count in it, and a new one starts them again.
  nonisolated static func volume(of url: URL) -> String? {
    var st = stat()
    guard stat(url.path, &st) == 0, let u = FSEventsCopyUUIDForDevice(st.st_dev) else { return nil }
    return CFUUIDCreateString(nil, u) as String
  }
  /* changes come in bursts (a save is a write and a rename): gathered, and read a moment after */
  @MainActor private func gather(_ c: LibraryChange, _ id: UInt64) {
    gathered.formUnion(c); last = max(last, id)
    guard !pending else { return }
    pending = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
      MainActor.assumeIsolated {
        guard let self else { return }
        let c = self.gathered, id = self.last; self.gathered = LibraryChange(); self.pending = false
        self.action(c, id)
      }
    }
  }

  deinit {
    if let stream { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) }
  }
}

/* the library's file work timed for the scale trial: "scale io.<what> <ms> <count> <1 on the main thread>" */
enum FileWork {
  nonisolated static let on = false
  nonisolated static func say(_ what: String, _ ms: Double, _ n: Int, main: Bool) {
    guard on else { return }
    FileHandle.standardError.write(String(format: "scale io.%@ %.2f %d %d\n", what, ms, n, main ? 1 : 0).data(using: .utf8)!)
  }
  nonisolated static func time<T>(_ what: String, _ n: Int = 0, _ body: () throws -> T) rethrows -> T {
    guard on else { return try body() }
    let t = DispatchTime.now().uptimeNanoseconds
    defer {
      let ms = Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6
      FileHandle.standardError.write(String(format: "scale io.%@ %.2f %d %d\n", what, ms, n, Thread.isMainThread ? 1 : 0).data(using: .utf8)!)
    }
    return try body()
  }
}

/* what the worker hands the main thread, made there and read here only */
final class Handed<T>: @unchecked Sendable { let value: T; init(_ v: T) { value = v } }
/* a value filled in later, by the worker's answer */
final class Box<T> { var items: T; init(_ v: T) { items = v } }

/// How a note or a memo sent to the worker came out.
enum NoteKept {
  case written
  /// The file changed elsewhere since the editor read it: left as it is.
  case changed
  case failed(String)
  /* nil when the file holds `expecting`; a missing file holds nothing */
  nonisolated static func changed(_ file: URL, _ expecting: String) -> NoteKept? {
    ((try? String(contentsOf: file, encoding: .utf8)) ?? "") == expecting ? nil : .changed
  }
}
