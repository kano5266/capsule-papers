/* a library is a folder; a paper is a folder in it holding <key>/<key>.bib, its record, and its files; a folder with no
   <key>.bib is a stray, left alone. Whoever holds a Library reads the folder again to see changes made elsewhere */
import Foundation
import CommonRules

public enum Reading: String, CaseIterable {
  case toRead = "toread", read
  public var name: LocalizedStringResource { self == .toRead ? "To Read" : LocalizedStringResource("Read", comment: "reading status: the paper has been read") }
  public var label: String { String(localized: name) }
}

public struct Paper: Identifiable, Equatable, Sendable {
  public var entry: BibEntry { didSet { tagList = Self.tags(of: entry) } }
  public var files: [String]   /* by name, but the .bib and the originals */
  public var originals: [String] = []   /* <name>.orig.pdf, not listed */
  public var marked: Set<String> = []   /* the documents differing from their originals */
  public var folders: Set<String> = []   /* the files that are folders, a package not one: never read inside */

  public init(entry: BibEntry, files: [String], originals: [String] = [], marked: Set<String> = [], folders: Set<String> = []) {
    self.entry = entry; self.files = files; self.originals = originals; self.marked = marked; self.folders = folders
    tagList = Self.tags(of: entry)
  }
  public var id: String { entry.key }
  public var key: String { entry.key }
  public var starred: Bool { entry["starred"]?.lowercased() == "yes" }
  /* JabRef's field; nil for another of JabRef's values (skimmed). Not whether it was opened: LibraryInfo.unseen */
  public var reading: Reading? { entry["readstatus"].flatMap { Reading(rawValue: $0.lowercased()) } }

  public var title: String { entry.plainTitle }
  public var authors: [String] { entry.names.map { Library.displayName($0) } }
  public var year: String { entry.year }
  public var venue: String {
    if let f = venueField { return BibTeX.plain(entry[f] ?? "") }
    return entry["eprint"] != nil ? "arXiv" : ""
  }
  var venueField: String? {
    ["journal", "booktitle", "publisher", "school", "institution", "howpublished"].first { entry[$0] != nil }
  }
  public func venueShown(own: [String: String]) -> String { venueShort(own: own) ?? venue }
  public func venueShort(own: [String: String]) -> String? { Venues.short(venue, year: year, own: own) }
  /* by whole surname: "De Toni", "von Kügelgen" */
  public var shortAuthors: String {
    let a = entry.names.map(BibTeX.lastName)
    return a.count > 2 ? "\(a[0]) et al." : a.joined(separator: " & ")
  }
  /* files are in role order, so the first PDF is a preprint before the rest */
  public var mainDocument: String? {
    let paper = Documents.file(.paper, key: key)
    return files.contains(paper) ? paper : files.first(where: Documents.isPDF)
  }
  public var added: String { entry["added"] ?? "" }
  /* parsed once per entry: the sidebar's counts and a tag's list ask every paper for them at every redraw */
  public var tags: [String] {
    get { tagList }
    set { entry["tags"] = newValue.isEmpty ? nil : newValue.joined(separator: ", ") }
  }
  private var tagList: [String]
  private static func tags(of e: BibEntry) -> [String] {
    (e["tags"] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
  }
  /* the entry for a project's refs.bib or a copy: the tags are the reader's, not the paper's */
  public var shared: String { var e = entry; e["tags"] = nil; return e.text }
  public var arXiv: String? { entry.arXiv }
  var isPreprint: Bool { entry.isPreprint }
  public var doi: String? { entry.doi }
  public func carries(_ tag: String) -> Bool { tags.contains { TagName.within($0, tag) } }
  public var hasPDF: Bool { files.contains(where: Documents.isPDF) }
  /// A PDF that may be the paper itself: one not named as its slides, poster, supplement or code. A PDF dropped on it
  /// keeps its own name, and its role reads Other.
  public var hasPaperPDF: Bool {
    files.contains { f in Documents.isPDF(f) && Documents.role(of: f, key: key).map { ![.slides, .poster, .supplement, .code].contains($0) } == true }
  }
  public var publishedDOI: String? { entry.publishedDOI }
}

public struct Stray: Identifiable, Equatable {
  public var name: String
  public var files: [String]
  public var id: String { name }
}

public final class Library {
  public let root: URL
  public private(set) var papers: [Paper] = []
  public private(set) var strays: [Stray] = []
  public private(set) var info = LibraryInfo()
  private var index: [String: Int] = [:]
  /// Moves at every change to the papers, the strays or library.json.
  public private(set) var version = 0
  /// The folders the last read read again: what was kept of their files is let go.
  public private(set) var changed: Set<String> = []
  /* the papers' folders and the library's file written here since the window last took them: it reads those again, not
     the whole folder; what is missed here still comes back through the folder's watcher, by name */
  private var written = LibraryChange()
  /* a count of the writes made here, and the count at each folder's and the library file's last write: a read made on
     the worker before one of them is not taken for that folder (take) */
  private var writes = 0, wroteAt: [String: Int] = [:], infoWroteAt = 0
  private func noteWrite(_ key: String) { written.keys.insert(key); writes += 1; wroteAt[key] = writes }
  public func wrote(_ key: String) { noteWrite(key) }
  public func takeWritten() -> LibraryChange {
    defer { written = LibraryChange() }
    return written
  }
  /* library.json's date as last read or written here */
  private var infoDate: Date?
  /* a folder's date moves when a file is put in, taken out or saved (an atomic write puts a new file in its place) */
  public struct Seen: Equatable {
    public var date: Date?
    /* the .bib's as it was before it was read: one written over in place leaves its folder's date as it was */
    var bibDate: Date?, bibSize: Int?
    public var paper: Paper?, stray: Stray?
  }
  private var seen: [String: Seen] = [:]
  /* a reader writes into a document in place, which leaves its folder's date as it was */
  private var docDates: [String: [String: Date?]] = [:]
  /// Shown from the cache (restore), and the files not yet read for what moved since (verify, then settle).
  public private(set) var verifying = false
  /* the folders shown from the cache that nothing here has read or written since */
  private var unverified: Set<String> = []

  public init(root: URL) { self.root = root }

  /* ---------- a folder as a library ---------- */

  /* a folder holding other things gets a papers/, so they are not read as strays */
  public static func place(in folder: URL) -> URL {
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") || $0.hasSuffix(".icloud") }
    return names.isEmpty || isLibrary(folder) ? folder : folder.appendingPathComponent("papers")
  }
  /* .<name>.icloud: the file put away by iCloud */
  public static func isLibrary(_ folder: URL) -> Bool {
    let fm = FileManager.default
    let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
    if names.contains(LibraryInfo.name) || names.contains(".\(LibraryInfo.name).icloud") { return true }
    return names.contains { n in
      let inside = (try? fm.contentsOfDirectory(atPath: folder.appendingPathComponent(n).path)) ?? []
      return inside.contains("\(n).bib") || inside.contains(".\(n).bib.icloud")
    }
  }

  /* ---------- reading ---------- */

  /// `progress`: the folders read so far and how many there are, told every hundred.
  public func load(progress: ((Int, Int) -> Void)? = nil) { load(progress: progress, checking: false) }
  /// Off the main thread, on a library restored from the cache: each folder's record read again if the folder, its.bib
  /// or a marked-up document has moved since it was kept, and the folders come and gone. `settle` hands it on.
  public func verify() { load(progress: nil, checking: true) }
  /// As `verify`, when the folder watcher's history says which folders changed since the cache was kept: those read
  /// again, the rest taken as the cache has them.
  public func verify(keys: Set<String>) {
    load(keys: keys)
    unverified = []; verifying = false
  }
  private func load(progress: ((Int, Int) -> Void)?, checking: Bool) {
    let fm = FileManager.default
    try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey]
    let items = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: keys)) ?? []
    var done = 0
    let folders = progress == nil ? 0 : items.filter { u in
      let n = u.lastPathComponent
      return !n.hasPrefix(".") && n != People.folder && (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }.count
    var papers: [Paper] = [], strays: [Stray] = [], now: [String: Seen] = [:], fresh = Set<String>()
    for (name, url) in items.map({ ($0.lastPathComponent, $0) }).sorted(by: { $0.0 < $1.0 })
    where !name.hasPrefix(".") && name != People.folder {
      let v = try? url.resourceValues(forKeys: Set(keys))
      guard v?.isDirectory == true else { continue }
      if let progress, done % 100 == 0 { progress(done, folders) }
      done += 1
      let date = v?.contentModificationDate
      let kept = seen[name].flatMap { s in
        s.date != nil && s.date == date && Self.same(docDates[name], in: url) && (!checking || !unverified.contains(name) || Self.same(bibOf: s, in: url)) ? s : nil
      }
      let read = kept ?? Self.read(name, in: root, date: date)
      if kept == nil { fresh.insert(name); docDates[name] = Self.docDates(read.paper, in: url) }
      now[name] = read
      if let p = read.paper { papers.append(p) } else if let s = read.stray { strays.append(s) }
    }
    seen = now; changed = fresh
    if checking { unverified = []; verifying = false } else { unverified.subtract(fresh); unverified.formIntersection(now.keys) }
    let info = LibraryInfo.read(root)
    infoDate = Self.infoDate(root)
    if papers != self.papers || strays != self.strays || info != self.info {
      self.papers = papers; self.strays = strays; self.info = info
      reindex(); version += 1
    }
  }
  private static func infoDate(_ root: URL) -> Date? {
    (try? root.appendingPathComponent(LibraryInfo.name).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
  }
  /* read again whatever their dates: a file written over in place leaves its folder's date as it was */
  public func load(keys: Set<String>) {
    var changed = false
    self.changed = keys
    unverified.subtract(keys)
    for name in keys.sorted() where !name.hasPrefix(".") && name != People.folder {
      let (read, dates) = Self.readFolder(name, in: root)
      if put(name, read, dates) { changed = true }
    }
    if changed { version += 1 }
  }
  /* a folder as read, nil for one no longer there; nil when it is not a folder */
  private static func readFolder(_ name: String, in root: URL) -> (Seen?, [String: Date?]?) {
    let dir = root.appendingPathComponent(name)
    let date = (try? dir.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir) && isDir.boolValue else { return (nil, nil) }
    let read = Self.read(name, in: root, date: date)
    return (read, Self.docDates(read.paper, in: dir))
  }
  /* a folder as read put in its place: true when its paper or stray is not what it was */
  private func put(_ name: String, _ read: Seen?, _ dates: [String: Date?]?) -> Bool {
    var changed = false
    seen[name] = read
    docDates[name] = dates
    if let i = index[name] {
      if let p = read?.paper { if p != papers[i] { papers[i] = p; changed = true } }
      else { papers.remove(at: i); reindex(); changed = true }
    } else if let p = read?.paper {
      let at = papers.firstIndex { $0.key > name } ?? papers.count   /* as load() orders them */
      papers.insert(p, at: at); reindex(); changed = true
    }
    let s = strays.firstIndex { $0.name == name }
    if let st = read?.stray { if let s { if strays[s] != st { strays[s] = st; changed = true } } else { strays.append(st); strays.sort { $0.name < $1.name }; changed = true } }
    else if let s { strays.remove(at: s); changed = true }
    return changed
  }

  /* ---------- read on the worker (LibraryWorker), taken on the main thread ---------- */

  /// What a read on the worker needs of this library, taken on the main thread when the read is asked for.
  public struct Known: @unchecked Sendable {
    fileprivate let seen: [String: Seen], docDates: [String: [String: Date?]], stamp: Int
  }
  /// `whole`: what each folder was when last read, for a read of every folder to read only those that moved.
  public func known(whole: Bool) -> Known { Known(seen: whole ? seen : [:], docDates: whole ? docDates : [:], stamp: writes) }
  /// For a read of named folders asked for when the stamp was `stamp`.
  public static func known(stamp: Int) -> Known { Known(seen: [:], docDates: [:], stamp: stamp) }
  /// Folders read on the worker, to be taken in by `take` on the main thread.
  public struct Read: @unchecked Sendable {
    fileprivate var folders: [String: (Seen?, [String: Date?]?)] = [:]
    fileprivate var fresh: Set<String> = []
    /* a whole read: every folder as it is, those gone since, and the papers and strays in order, made on the worker */
    fileprivate var now: [String: Seen] = [:], dates: [String: [String: Date?]] = [:], removed: Set<String> = []
    fileprivate var papers: [Paper] = [], strays: [Stray] = []
    fileprivate var info: LibraryInfo?, infoDate: Date?
    fileprivate var whole = false, people = false
    fileprivate let stamp: Int
    /// How long the read took, in seconds.
    public var took: Double = 0
    public var count: Int { whole ? now.count : folders.count }
  }
  /// The folders `change` names as they are now, or every folder, those whose date is as `known` has it kept from it.
  /// Made off the main thread: it reads only files.
  public static func read(_ change: LibraryChange, root: URL, known: Known) -> Read {
    let began = Date()
    var r = Read(stamp: known.stamp)
    r.people = change.people
    if change.everything {
      r.whole = true
      let fm = FileManager.default
      let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey]
      for url in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: keys)) ?? [] {
        let name = url.lastPathComponent
        guard !name.hasPrefix("."), name != People.folder else { continue }
        let v = try? url.resourceValues(forKeys: Set(keys))
        guard v?.isDirectory == true else { continue }
        let date = v?.contentModificationDate
        if let s = known.seen[name], s.date != nil, s.date == date, same(known.docDates[name], in: url) {
          r.now[name] = s; r.dates[name] = known.docDates[name] ?? [:]
        } else {
          let s = read(name, in: root, date: date)
          r.now[name] = s; r.dates[name] = docDates(s.paper, in: url); r.fresh.insert(name)
        }
      }
      r.removed = Set(known.seen.keys).subtracting(r.now.keys)
      let names = r.now.keys.sorted()
      r.papers = names.compactMap { r.now[$0]?.paper }; r.strays = names.compactMap { r.now[$0]?.stray }
      r.info = LibraryInfo.read(root); r.infoDate = infoDate(root)
    } else {
      for name in change.keys where !name.hasPrefix(".") && name != People.folder { r.folders[name] = readFolder(name, in: root) }
      if change.info { r.info = LibraryInfo.read(root); r.infoDate = infoDate(root) }
    }
    r.took = Date().timeIntervalSince(began)
    return r
  }
  /// A read made on the worker taken in, and the change it makes. A folder already read or written here as it is, the
  /// echo of the watcher's report of a write made here, changes nothing. A folder or the library file written here
  /// after the read was asked for is left as it is: the write read it here already, and the read may come from before
  /// it. `always`: every folder taken, whatever was written here since, for the worker's own copy of the library, which
  /// takes every read the worker makes, in the order made.
  public func take(_ r: Read, always: Bool = false) -> LibraryChange {
    var change = LibraryChange()
    change.people = r.people
    let stale = always ? [] : Set(wroteAt.filter { $0.value > r.stamp }.keys)
    var differs = false
    if r.whole {
      /* what moved is known by name, so the change names it, as the watcher's would: nothing whole is made again */
      let moved = r.fresh.union(r.removed).subtracting(stale)
      if stale.isEmpty {
        seen = r.now; docDates = r.dates
        if !moved.isEmpty { papers = r.papers; strays = r.strays; reindex(); differs = true }
      } else {
        var now = r.now, dates = r.dates
        for name in stale { now[name] = seen[name]; dates[name] = docDates[name] }
        let names = now.keys.sorted()
        let ps = names.compactMap { now[$0]?.paper }, ss = names.compactMap { now[$0]?.stray }
        seen = now; docDates = dates
        if ps != papers || ss != strays { papers = ps; strays = ss; reindex(); differs = true }
      }
      unverified.subtract(moved); if !unverified.isEmpty { unverified.formIntersection(seen.keys) }
      changed = moved; change.keys = moved
    } else {
      var moved = Set<String>()
      for (name, (s, d)) in r.folders where !stale.contains(name) {
        unverified.remove(name)
        if put(name, s, d) { moved.insert(name) }
      }
      changed = moved; change.keys = moved
      differs = !moved.isEmpty
    }
    if let i = r.info, always || infoWroteAt <= r.stamp {
      infoDate = r.infoDate
      if i != info { info = i; differs = true; change.info = true }
    }
    if differs { version += 1 }
    return change
  }
  /* ---------- edits made here at once and written on the worker ---------- */

  /* the papers and the library file changed here, being written on the worker, since the window last took them */
  private var staged = LibraryChange()
  public func takeStaged() -> LibraryChange {
    defer { staged = LibraryChange() }
    return staged
  }
  /// The count of writes made here: an edit sent to the worker carries it, so its answer is not taken for what was
  /// written here after it.
  public var stamp: Int { writes }
  /// `paper`'s record changed here at once, for the worker to write: what it was, so the worker puts only the change on
  /// the record as the file holds it then. nil for a paper not here, which is saved as before.
  public func stage(_ paper: Paper) -> BibEntry? {
    guard let i = index[paper.key] else { return nil }
    let base = papers[i].entry
    writes += 1; wroteAt[paper.key] = writes; staged.keys.insert(paper.key)
    if base != paper.entry { papers[i].entry = paper.entry; version += 1 }
    return base
  }
  /// The library file changed here at once, for the worker to write.
  public func stage(_ info: LibraryInfo) {
    writes += 1; infoWroteAt = writes; staged.info = true
    if info != self.info { self.info = info; version += 1 }
  }
  /// A record's change, from what it was here to what it is now.
  public struct Edit: @unchecked Sendable {
    public let key: String, base: BibEntry, mine: BibEntry
    public init(key: String, base: BibEntry, mine: BibEntry) { self.key = key; self.base = base; self.mine = mine }
  }
  /// On the worker: each change put on the record as its file holds it now and written when that is not what the file
  /// holds, the library file written whole, and what was written read back, to be taken by `take`. A folder gone is not
  /// made again. What could not be written is named with why.
  public static func write(_ edits: [Edit], info: LibraryInfo?, root: URL, stamp: Int) -> (Read, [String: Error]) {
    let began = Date()
    var r = Read(stamp: stamp), failed: [String: Error] = [:]
    for e in edits {
      let (now, _) = readFolder(e.key, in: root)
      do {
        guard let now else { throw CocoaError(.fileNoSuchFile) }
        let theirs = now.paper?.entry
        let out = theirs.map { carry(from: e.base, to: e.mine, onto: $0) } ?? e.mine
        if out != theirs {
          try Data(out.text.utf8).write(to: root.appendingPathComponent(e.key).appendingPathComponent("\(e.key).bib"), options: .atomic)
        }
      } catch { failed[e.key] = error }
      r.folders[e.key] = readFolder(e.key, in: root)
    }
    if let info {
      do { try info.write(root) } catch { failed[LibraryInfo.name] = error }
      r.info = LibraryInfo.read(root); r.infoDate = infoDate(root)
    }
    r.took = Date().timeIntervalSince(began)
    return (r, failed)
  }
  public func loadInfo() {
    let i = LibraryInfo.read(root)
    infoDate = Self.infoDate(root)
    if i != info { info = i; version += 1 }
  }
  private static func read(_ name: String, in root: URL, date: Date?) -> Seen {
    let fm = FileManager.default, dir = root.appendingPathComponent(name)
    let stat = bibStat(name, in: dir)
    /* only a directory is asked whether it is a package (a Keynote file can be): at 20,000 papers the listing is as
       fast as by names alone, asking every file both a third slower */
    let listed = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
    let files = listed.map(\.lastPathComponent).filter { !$0.hasPrefix(".") }.sorted()
    let folders = Set(listed.filter { u in
      (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true && (try? u.resourceValues(forKeys: [.isPackageKey]))?.isPackage != true
    }.map(\.lastPathComponent))
    let bib = dir.appendingPathComponent("\(name).bib")
    if let text = try? String(contentsOf: bib, encoding: .utf8), var entry = BibTeX.parse(text).first {
      entry.key = name   /* the folder names the paper; a key written otherwise is put right when next saved */
      let all = files.filter { $0 != "\(name).bib" }, originals = all.filter(Documents.isOriginal)
      let docs = all.filter { !Documents.isOriginal($0) }
      let marked = Set(docs.filter { originals.contains(Documents.original(of: $0)) && Self.marked(dir.appendingPathComponent($0), dir.appendingPathComponent(Documents.original(of: $0))) })
      let p = Paper(entry: entry, files: Self.ordered(docs, key: name), originals: originals, marked: marked, folders: folders.intersection(docs))
      return Seen(date: date, bibDate: stat.date, bibSize: stat.size, paper: p)
    }
    return Seen(date: date, bibDate: stat.date, bibSize: stat.size, stray: Stray(name: name, files: files))
  }
  private static func bibStat(_ name: String, in dir: URL) -> (date: Date?, size: Int?) {
    let v = try? dir.appendingPathComponent("\(name).bib").resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
    return (v?.contentModificationDate, v?.fileSize)
  }
  private static func same(bibOf s: Seen, in dir: URL) -> Bool {
    let now = bibStat(dir.lastPathComponent, in: dir)
    return now.date == s.bibDate && now.size == s.bibSize
  }
  private static func docDates(_ p: Paper?, in dir: URL) -> [String: Date?] {
    guard let p, !p.originals.isEmpty else { return [:] }
    var out: [String: Date?] = [:]
    for f in p.files where p.originals.contains(Documents.original(of: f)) {
      out[f] = (try? dir.appendingPathComponent(f).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }
    return out
  }
  private static func same(_ kept: [String: Date?]?, in dir: URL) -> Bool {
    guard let kept, !kept.isEmpty else { return true }
    return kept.allSatisfy { f, d in (try? dir.appendingPathComponent(f).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate == d }
  }
  /* a read made off the main thread at launch */
  public func adopt(_ other: Library, keepChanged: Bool = false) {
    papers = other.papers; strays = other.strays; info = other.info; seen = other.seen; docDates = other.docDates; infoDate = other.infoDate
    verifying = other.verifying; unverified = other.unverified; cacheGeneration = other.cacheGeneration; cacheEvents = other.cacheEvents
    changed = keepChanged ? other.changed : []; reindex(); version += 1   /* Shelf.prepared makes what is made of it, nothing kept to let go */
  }

  /* ---------- the cache (LibraryCache) ---------- */

  /// What the last read found, from the cache's file: shown until `verify` has read what moved since. False, and
  /// nothing taken, for a cache that cannot be read.
  public func restore(_ data: Data, log: Data? = nil) -> Bool {
    guard let kept = LibraryCache.read(data, log: log, root: root) else { return false }
    seen = kept.seen; docDates = kept.docDates; cacheGeneration = kept.generation; cacheEvents = kept.events
    let names = seen.keys.sorted()
    papers = names.compactMap { seen[$0]?.paper }; strays = names.compactMap { seen[$0]?.stray }
    info = LibraryInfo.read(root); infoDate = Self.infoDate(root)
    unverified = Set(names); verifying = true
    changed = []; reindex(); version += 1
    return true
  }
  /// What `checked`, restored from the same cache and verified, found moved, taken for the folders nothing here has
  /// read or written since: what was read here is the files' already, and the watcher brings what moves after.
  public func settle(_ checked: Library) {
    guard verifying else { return }
    let moved = checked.changed.union(unverified.subtracting(checked.seen.keys))
    var byKey = Dictionary(papers.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
    var strayed = Dictionary(strays.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
    var taken = Set<String>(), differs = false
    for name in moved where unverified.contains(name) || (seen[name] == nil && byKey[name] == nil && strayed[name] == nil) {
      let s = checked.seen[name]
      seen[name] = s; docDates[name] = checked.docDates[name]
      differs = differs || byKey[name] != s?.paper || strayed[name] != s?.stray
      byKey[name] = s?.paper; strayed[name] = s?.stray
      taken.insert(name)
    }
    unverified = []; verifying = false; changed = taken
    guard differs else { return }
    papers = byKey.values.sorted { $0.key < $1.key }; strays = strayed.values.sorted { $0.name < $1.name }
    reindex(); version += 1
  }
  /// The id of the cache's file as last made or read here, which its log's lines carry; nil before either.
  public private(set) var cacheGeneration: String?
  /// The last of the watcher's events the cache read here held the change of.
  public private(set) var cacheEvents: LibraryCache.Events?
  /// The cache's file as the library stands, made anew under a new id, to be made off the main thread; nil while it is
  /// being verified. `events`: the last of the watcher's events whose change the library now holds.
  public func cached(events: LibraryCache.Events? = nil) -> (() -> Data?)? {
    guard !verifying else { return nil }
    let root = root, seen = seen, docDates = docDates, generation = UUID().uuidString
    cacheGeneration = generation
    return { LibraryCache.data(root: root, generation: generation, events: events, seen: seen, docDates: docDates) }
  }
  /// The lines for the cache's log, each of `names` as it now is, to be made off the main thread; nil while the library
  /// is being verified or before the file was made or read here.
  public func cachedLines(_ names: Set<String>, events: LibraryCache.Events? = nil) -> (() -> Data)? {
    guard !verifying, let generation = cacheGeneration else { return nil }
    let records = names.sorted().map { (name: $0, seen: seen[$0], docs: docDates[$0] ?? [:]) }
    return { LibraryCache.lines(generation: generation, events: events, records) }
  }
  /* an edit made on a record shown from the cache before the files were read: if its.bib has moved since, what the edit
     changed is put on the record the file holds now, not on the one kept */
  private func checked(_ paper: Paper) -> Paper {
    guard unverified.remove(paper.key) != nil, let was = seen[paper.key], let base = was.paper?.entry else { return paper }
    let dir = folder(paper.key)
    let date = (try? dir.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    guard date != was.date || !Self.same(bibOf: was, in: dir) else { return paper }
    let now = Self.read(paper.key, in: root, date: date)
    seen[paper.key] = now; docDates[paper.key] = Self.docDates(now.paper, in: dir)
    guard var p = now.paper else { return paper }
    p.entry = Self.carry(from: base, to: paper.entry, onto: p.entry)
    return p
  }
  public static func carry(from base: BibEntry, to mine: BibEntry, onto theirs: BibEntry) -> BibEntry {
    var out = theirs
    if mine.type != base.type { out.type = mine.type }
    var names: [String] = []
    for f in base.fields + mine.fields where !names.contains(f.name) { names.append(f.name) }
    for n in names where base[n] != mine[n] { out[n] = mine[n] }
    return out
  }
  private func reindex() { index = Dictionary(papers.enumerated().map { ($1.key, $0) }, uniquingKeysWith: { a, _ in a }) }

  public func paper(_ key: String) -> Paper? { index[key].map { papers[$0] } }
  public func folder(_ key: String) -> URL { root.appendingPathComponent(key) }
  public func noteURL(_ key: String) -> URL { folder(key).appendingPathComponent(Documents.note(key)) }

  public static func ordered(_ files: [String], key: String) -> [String] {
    func rank(_ f: String) -> Int {
      if f == Documents.note(key) { return 50 }
      guard let r = Documents.role(of: f, key: key), r != .other else { return 99 }
      return Documents.Role.allCases.firstIndex(of: r) ?? 99
    }
    guard files.count > 1 else { return files }
    let ranks = Dictionary(files.map { ($0, rank($0)) }, uniquingKeysWith: { a, _ in a })
    return files.sorted { (ranks[$0]!, $0) < (ranks[$1]!, $1) }
  }

  /* ---------- writing ---------- */

  /* if the library has the paper already, that one is brought up to date and returned */
  @discardableResult public func add(_ entry: BibEntry) throws -> Paper {
    var entry = entry
    if let d = entry["doi"] { entry["doi"] = Lookup.cleanDOI(d) ?? d }
    if let e = entry["eprint"], (entry["archiveprefix"]?.lowercased() ?? "arxiv") == "arxiv" { entry["eprint"] = Lookup.cleanArXiv(e) ?? e }
    /* a front page's marks on names: Xu*, equal contribution */
    for f in ["author", "editor"] { if let v = entry[f] { entry[f] = BibTeX.unmarked(v) } }
    if let found = same(as: entry) {
      var p = found
      p.entry = Record.merge(p.entry, with: entry)
      try save(p)
      return p
    }
    var e = entry
    e.key = uniqueKey(Citekey.make(entry))
    try FileManager.default.createDirectory(at: folder(e.key), withIntermediateDirectories: true)
    let p = Paper(entry: e, files: [])
    try save(p)
    return p
  }

  public func save(_ paper: Paper) throws {
    let paper = checked(paper)
    try write(Data(paper.entry.text.utf8), to: folder(paper.key).appendingPathComponent("\(paper.key).bib"))
    if let i = index[paper.key] { if papers[i].entry != paper.entry { papers[i].entry = paper.entry; version += 1 } } else { load(keys: [paper.key]) }
  }

  public func save(_ info: LibraryInfo) throws {
    try info.write(root)
    written.info = true; writes += 1; infoWroteAt = writes
    infoDate = Self.infoDate(root)
    if info != self.info { self.info = info; version += 1 }
  }

  /* `named`: the name it keeps, else one by its role */
  @discardableResult public func attach(_ data: Data, to key: String, named: String? = nil) throws -> String {
    guard var p = paper(key) else { throw CocoaError(.fileNoSuchFile) }
    let dir = folder(key)
    for f in p.files + p.originals where f.hasSuffix(".pdf") {
      if let d = try? Data(contentsOf: dir.appendingPathComponent(f)), d == data {
        return Documents.isOriginal(f) ? Documents.document(ofOriginal: f) : f
      }
    }
    let name = named.map { Documents.free($0, in: p.files + p.originals) } ?? Documents.name(for: data, key: key, files: p.files)
    try write(data, to: dir.appendingPathComponent(name))
    p.files = Self.ordered(p.files + [name], key: key)
    if let i = index[key] { papers[i] = p; version += 1 }
    return name
  }

  /* copied, not read, so a large one is never held in memory; the window copies off the main thread instead, with
     freeName and adopt */
  @discardableResult public func attach(contentsOf url: URL, to key: String) throws -> String {
    guard let name = freeName(for: url.lastPathComponent, in: key) else { throw CocoaError(.fileNoSuchFile) }
    try FileManager.default.copyItem(at: url, to: folder(key).appendingPathComponent(name))
    noteWrite(key)
    adopt(name, in: key)
    return name
  }
  /* `also`: the names given the rest of the same drop */
  public func freeName(for name: String, in key: String, also: [String] = []) -> String? {
    guard let p = paper(key) else { return nil }
    return Documents.free(name, in: p.files + p.originals + ["\(key).bib"] + also)
  }
  public func adopt(_ name: String, in key: String) {
    guard var p = paper(key) else { return }
    let v = try? folder(key).appendingPathComponent(name).resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
    if v?.isDirectory == true && v?.isPackage != true { p.folders.insert(name) }
    if !p.files.contains(name) { p.files = Self.ordered(p.files + [name], key: key) }   /* the watcher may have listed it first */
    if let i = index[key] { papers[i] = p; version += 1 }
  }

  public func detach(_ file: String, from key: String) throws {
    guard var p = paper(key) else { return }
    let dir = folder(key), fm = FileManager.default
    for f in [file, Documents.original(of: file)] where fm.fileExists(atPath: dir.appendingPathComponent(f).path) {
      try fm.removeItem(at: dir.appendingPathComponent(f))
    }
    noteWrite(key)
    p.files.removeAll { $0 == file }
    if let i = index[key] { papers[i] = p; version += 1 }
  }

  public func note(_ text: String, to key: String) throws {
    guard var p = paper(key), !text.isEmpty else { return }
    let url = noteURL(key)
    let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    let body = old.isEmpty ? text : old + (old.hasSuffix("\n") ? "\n" : "\n\n") + text
    try write(Data((body.hasSuffix("\n") ? body : body + "\n").utf8), to: url)
    if !p.files.contains(Documents.note(key)) { p.files = Self.ordered(p.files + [Documents.note(key)], key: key) }
    if let i = index[key] { papers[i] = p; version += 1 }
  }

  public func setNote(_ text: String, of key: String) throws {
    guard var p = paper(key) else { return }
    try write(Data(text.utf8), to: noteURL(key))
    if !p.files.contains(Documents.note(key)) { p.files = Self.ordered(p.files + [Documents.note(key)], key: key) }
    if let i = index[key] { papers[i] = p; version += 1 }
  }

  private func write(_ data: Data, to url: URL) throws {
    try data.write(to: url, options: .atomic)
    let dir = url.deletingLastPathComponent()
    if dir.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL { noteWrite(dir.lastPathComponent) }
  }

  /* ---------- removing and renaming ---------- */

  /* returns how many papers changed */
  @discardableResult public func renameTag(_ old: String, to new: String) throws -> Int {
    load()
    let new = TagName.clean(new)
    guard !new.isEmpty, new != old else { return 0 }
    func moved(_ t: String) -> String? { TagName.moved(t, from: old, to: new) }
    var n = 0
    for var p in papers where p.tags.contains(where: { moved($0) != nil }) {
      var out: [String] = []
      for t in p.tags.map({ moved($0) ?? $0 }) where !out.contains(t) { out.append(t) }
      p.tags = out
      try write(Data(p.entry.text.utf8), to: folder(p.key).appendingPathComponent("\(p.key).bib"))
      n += 1
    }
    var i = info
    i.tags = Dictionary(i.tags.map { (moved($0.key) ?? $0.key, $0.value) }, uniquingKeysWith: { a, _ in a })
    i.declined = i.declined?.mapValues { Array(Set($0.map { moved($0) ?? $0 })).sorted() }
    try i.write(root)
    load()
    return n
  }

  /* returns how many papers changed */
  @discardableResult public func removeTag(_ tag: String) throws -> Int {
    load()
    var n = 0
    for var p in papers where p.carries(tag) {
      p.tags = p.tags.filter { !TagName.within($0, tag) }
      try write(Data(p.entry.text.utf8), to: folder(p.key).appendingPathComponent("\(p.key).bib"))
      n += 1
    }
    var i = info
    i.tags = i.tags.filter { !TagName.within($0.key, tag) }
    i.declined = i.declined?.mapValues { $0.filter { !TagName.within($0, tag) } }.filter { !$0.value.isEmpty }
    try i.write(root)
    load()
    return n
  }

  /* ---------- keys and duplicates ---------- */

  /* a key is letters and digits, so the underscore is always the suffix's */
  public func uniqueKey(_ base: String) -> String {
    let taken = Set(papers.map(\.key) + strays.map(\.name))
    return Names.free(base, { "\(base)_\($0)" }) { taken.contains($0) || FileManager.default.fileExists(atPath: self.folder($0).path) }
  }

  /* one paper, one entry, whether it came as a preprint or published, retitled or not */
  public func same(as entry: BibEntry) -> Paper? {
    let e = Paper(entry: entry, files: [])
    if let a = e.arXiv, let p = papers.first(where: { $0.arXiv == a }) { return p }
    if let d = e.publishedDOI, let p = papers.first(where: { $0.doi == d }) { return p }
    let t = Titles.squeezed(e.title)
    guard t.count >= 12 else { return nil }
    return papers.first { Titles.squeezed($0.title) == t && Same.agree($0.entry, entry) } ?? papers.first { Same.retitled($0.entry, entry) }
  }
  /* "Kanamori, Kentaro" as Kentaro Kanamori */
  public static func displayName(_ name: String) -> String {
    let n = BibTeX.plain(name)
    guard let comma = n.firstIndex(of: ",") else { return n }
    let last = n[..<comma].trimmingCharacters(in: .whitespaces), first = n[n.index(after: comma)...].trimmingCharacters(in: .whitespaces)
    return first.isEmpty ? last : "\(first) \(last)"
  }
}

/* ---------- the citekey ---------- */

public enum Citekey {

  /* kanamori2020dace */
  public static func make(_ e: BibEntry) -> String {
    let first = e.names.first.map(BibTeX.lastName) ?? ""
    let when = e["year"] ?? e["date"] ?? ""
    let year = when.range(of: "[0-9]{4}", options: .regularExpression).map { String(when[$0]) } ?? ""
    let title = BibTeX.plain(e["title"] ?? "")
    /* kana tells a Japanese paper: read as Chinese, 山田 is shantian, not yamada, and its title has no spaces */
    let japanese = (title + (e["author"] ?? "")).unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) }
    let words = japanese ? romajiWords(title) : title.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).map(ascii).filter { !$0.isEmpty }
    let word = words.first { !Titles.small.contains($0) } ?? words.first ?? ""
    let key = (japanese ? romajiWords(first).joined() : ascii(first.lowercased())) + year + word
    return key.isEmpty ? "untitled" + year : key
  }

  static func romajiWords(_ s: String) -> [String] {
    let cf = s as CFString
    let tok = CFStringTokenizerCreate(nil, cf, CFRangeMake(0, CFStringGetLength(cf)), kCFStringTokenizerUnitWord, Locale(identifier: "ja") as CFLocale)
    var out: [String] = []
    while CFStringTokenizerAdvanceToNextToken(tok) != [] {
      let r = CFStringTokenizerGetCurrentTokenRange(tok)
      let word = (CFStringTokenizerCopyCurrentTokenAttribute(tok, kCFStringTokenizerAttributeLatinTranscription) as? String)
        ?? (CFStringCreateWithSubstring(nil, cf, r) as String)
      let a = ascii(word)
      if !a.isEmpty { out.append(a) }
    }
    return out
  }

  static func ascii(_ s: String) -> String {
    let latin = s.applyingTransform(.toLatin, reverse: false) ?? s
    let bare = latin.folding(options: [.diacriticInsensitive, .widthInsensitive, .caseInsensitive], locale: Locale(identifier: "en"))
    return String(bare.unicodeScalars.filter { ("a"..."z").contains($0) || ("0"..."9").contains($0) }.map(Character.init))
  }
}

