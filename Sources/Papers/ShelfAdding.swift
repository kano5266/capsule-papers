import AppKit
import SwiftUI
import PapersCore

/* what is being added, one thing after another, whatever path gave it: one work in the window's capsule, its count
   growing as more is given */
@MainActor final class AddingQueue {
  struct Batch { let adding: Shelf.Adding; let jobs: [Shelf.AddJob] }
  var waiting: [Batch] = []
  var task: Task<Void, Never>?
  var work: Int?
  var done = 0, total = 0
  var results: [Shelf.AddResult] = []
}

extension Shelf {
  /// What came of a thing given. `given`: the line given that found nothing, to be corrected and given again; `key`:
  /// the paper it came to.
  struct AddResult: Identifiable {
    enum Came { case added, updated, unchanged, missed }
    let id = UUID(); let text: String; let ok: Bool; var published = false; var given: String? = nil
    var came: Came = .added
    var key: String? = nil
  }

  /// What is given to add: lines of DOIs, arXiv ids, titles or BibTeX; PDFs and.bib files; a reference a paper prints,
  /// looked up first. `found` is told the reference's record before its paper is added; `then` what came of each thing
  /// given, once all are done or the work is stopped.
  struct Adding {
    var text = ""
    var files: [URL] = []
    var reference: String? = nil
    var tags: [String] = []
    var pdfOnAdd = Prefs.pdfOnAdd
    var found: ((Lookup.Found) -> Void)? = nil
    var then: (([AddResult]) -> Void)? = nil
  }
  enum AddJob { case material(PapersCore.Material, from: String, given: String?), file(URL), reference(String), failed(AddResult) }

  /* the one way a paper is added by hand: the Add Papers card, a paste, a drop, the palette, the reader's Add to
     Library. Each thing given says what came of it; a paper the library has already is brought up to date, never added
     twice */
  func add(_ a: Adding) {
    let jobs = Self.jobs(a), q = addingQueue
    q.waiting.append(.init(adding: a, jobs: jobs))
    q.total += jobs.count
    if let w = q.work { notices.progress(w, done: q.done, total: q.total) }
    else { q.work = notices.begin(.adding, total: q.total) { [weak q] in q?.task?.cancel() } }
    if q.task == nil { q.task = Task { await addQueued() } }
  }

  /* every material first, a .bib's entries each one, so the count is of papers */
  private static func jobs(_ a: Adding) -> [AddJob] {
    var jobs: [AddJob] = a.reference.map { [.reference($0)] } ?? []
    for m in Material.given(a.text) {
      var given: String? = nil
      if case .line(let l)? = m.statements.first { given = l }
      jobs.append(.material(m, from: named(m), given: given))
    }
    for url in a.files where url.pathExtension.lowercased() == "bib" {
      let entries = (try? String(contentsOf: url, encoding: .utf8)).map(Material.bibtex) ?? []
      if entries.isEmpty { jobs.append(.failed(AddResult(text: String(localized: "\(url.lastPathComponent) could not be read"), ok: false))) }
      jobs += entries.map { .material($0, from: String(localized: "\(named($0)) from \(url.lastPathComponent)", comment: "a BibTeX entry and the .bib file it came in"), given: nil) }
    }
    jobs += a.files.filter { $0.pathExtension.lowercased() != "bib" }.map(AddJob.file)
    return jobs
  }
  private static func named(_ m: PapersCore.Material) -> String {
    if let t = m.bibtex { return BibTeX.parse(t).first.map { String(localized: "“\(BibTeX.plain(Paper(entry: $0, files: []).title))”") } ?? String(localized: "the BibTeX") }
    guard case .line(let line)? = m.statements.first else { return "" }
    switch Lookup.Input.parse(line).first {
    case .doi(let d)?: return String(localized: "the DOI \(d)")
    case .arxiv(let a)?: return "arXiv:\(a)"
    case .isbn(let i)?: return String(localized: "the ISBN \(i)")
    case .page(let u)?: return u.host ?? u.absoluteString
    case .title(let t)?: return String(localized: "the title “\(t)”")
    default: return line
    }
  }

  /* the queue worked through; stopped, it ends after the thing in hand, what was added kept */
  private func addQueued() async {
    let q = addingQueue, day = ZoteroItem.now()
    var arrived: [String] = []
    while !q.waiting.isEmpty {
      let b = q.waiting.removeFirst()
      var out: [AddResult] = []
      for job in b.jobs {
        if Task.isCancelled { break }
        let (said, came) = await take(job, b.adding, day: day)
        out += said; arrived += came
        q.done += 1
        if let w = q.work { notices.progress(w, done: q.done, total: q.total) }
      }
      q.results += out
      b.adding.then?(out)
      if Task.isCancelled {
        for rest in q.waiting { rest.adding.then?([]) }
        q.waiting = []
      }
    }
    reload()
    markNew(arrived)
    let results = q.results, work = q.work
    q.task = nil; q.work = nil; q.done = 0; q.total = 0; q.results = []
    let said = results.count == 1 && results[0].published ? results[0].text : Self.summary(results)
    let failed = NoticeBoard.Failure.from(results.map { NoticeBoard.Line($0.text, ok: $0.ok) }, retry: results.compactMap(\.given))
    if let work { notices.end(work, said: said, failed: failed) }
  }

  /* what the capsule says of a work that went well: papers already there and unchanged are said only when nothing else
     came of it */
  static func summary(_ results: [AddResult]) -> String? {
    let added = results.filter { $0.ok && $0.came == .added }.count
    let updated = results.filter { $0.came == .updated }.count
    let unchanged = results.filter { $0.came == .unchanged }.count
    switch (added, updated) {
    case (0, 0): return unchanged == 0 ? nil : unchanged == 1 ? String(localized: "Already in Library") : inflected("^[\(unchanged) paper](inflect: true) already in Library")
    case (_, 0): return inflected("Added ^[\(added) paper](inflect: true)")
    case (0, _): return inflected("Updated ^[\(updated) paper](inflect: true)")
    default: return inflected("Added ^[\(added) paper](inflect: true), updated \(updated)")
    }
  }

  /* each a whole sentence, for its translation; returns what came of it and the papers new to the library */
  private func take(_ job: AddJob, _ a: Adding, day: String) async -> ([AddResult], [String]) {
    switch job {
    case .failed(let r): return ([r], [])
    case .material(let m, let from, let given): return await take(m, from: from, given: given, a, day: day)
    case .file(let url):
      let name = url.lastPathComponent
      guard let data = try? Data(contentsOf: url) else { return ([AddResult(text: String(localized: "\(name) could not be read"), ok: false)], []) }
      return await take(.file(data, name: name), from: name, given: nil, a, day: day)
    case .reference(let text):
      guard let f = await Lookup.reference(text, added: "") else {
        let shown = text.count > 80 ? String(text.prefix(78)) + "…" : text
        return ([AddResult(text: String(localized: "Nothing found for \(shown)"), ok: false)], [])
      }
      a.found?(f)
      let e = f.entry
      let line = e.publishedDOI ?? e.arXiv.map { "arXiv:\($0)" } ?? BibTeX.plain(e["title"] ?? "")
      let m = Material(statements: [.line(line)], ask: .find)
      return await take(m, from: Self.named(m), given: nil, a, day: day)
    }
  }
  private func take(_ given: PapersCore.Material, from: String, given line: String?, _ a: Adding, day: String) async -> ([AddResult], [String]) {
    let tags = a.tags, pdfOnAdd = a.pdfOnAdd
    let taken = await Material.take(given, added: day, Material.Services.live) { e in
      guard pdfOnAdd else { return nil }
      let had = await self.onWorker(nil) { library in library.load(); return library.same(as: e)?.hasPaperPDF ?? false }
      guard case .success(false) = had else { return nil }
      return await Lookup.findPDF(for: e, email: Lookup.email())
    }
    let pdf = taken.pdf
    func said(_ added: Library.Added, from: String? = nil, withPDF: Bool = false) -> ([AddResult], [String]) {
      switch added {
      case .new(let k):
        return ([AddResult(text: from.map { String(localized: "Added \(k) from \($0)") } ?? (withPDF ? String(localized: "Added \(k), with its PDF") : String(localized: "Added \(k)")), ok: true, key: k)], [k])
      case .updated(let k):
        return ([AddResult(text: from.map { String(localized: "Updated \(k) from \($0)") } ?? (withPDF ? String(localized: "Updated \(k), with its PDF") : String(localized: "Updated \(k)")), ok: true, came: .updated, key: k)], [])
      case .published(let k):
        let p = library.paper(k), venue = p.flatMap { $0.venueShort(own: venueNames) }
        return ([AddResult(text: venue.map { String(localized: "Updated \(k) to its \($0) \(p!.year) version") } ?? String(localized: "Updated \(k) to its published version"), ok: true, published: true, came: .updated, key: k)], [])
      case .unchanged(let k):
        return ([AddResult(text: String(localized: "\(k) is already in Library"), ok: true, came: .unchanged, key: k)], [])
      }
    }
    guard taken.found, let e = taken.entry else {
      if let e = taken.entry, case .success(let added) = await onWorker(nil, { library in try library.add(e, pdf: pdf, tags: tags) }) {
        if case .new(let k) = added { return ([AddResult(text: String(localized: "Added \(k) from \(from), no details found"), ok: false, key: k)], [k]) }
        return said(added, from: from)
      }
      return ([AddResult(text: String(localized: "Nothing found for \(from)"), ok: false, given: line)], [])
    }
    switch await onWorker(nil, { library in try library.add(e, pdf: pdf, tags: tags) }) {
    case .success(let added): return said(added, withPDF: taken.pdfFound)
    case .failure(let error): return ([AddResult(text: String(localized: "\(from) could not be added: \(error.localizedDescription)"), ok: false, given: line)], [])
    }
  }

  /* each PDF attached as it tells itself (Documents.fit), so one dropped on the wrong paper is not quietly made its
     own; a file already in the library (a paper's PDF dragged from the table) is left alone */
  func attachDropped(_ urls: [URL], to key: String) {
    let inside = library.root.standardizedFileURL.resolvingSymlinksInPath().path + "/"
    let files = urls.filter { u in
      let v = try? u.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey])
      return u.isFileURL && !u.standardizedFileURL.resolvingSymlinksInPath().path.hasPrefix(inside) && (v?.isRegularFile == true || v?.isDirectory == true)
    }
    guard paper(key) != nil, !files.isEmpty else { return }
    let others = files.filter { !Documents.isPDF($0.lastPathComponent) || (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
    let pdfs = files.filter { !others.contains($0) }
    /* read, told apart and written on the worker: a PDF read and parsed here held the window */
    onWorker([key], { library -> ([Attached], [String: LibraryInfo.Doubt]) in
      guard let p = library.paper(key) else { return ([], [:]) }
      var done: [Attached] = [], doubts: [String: LibraryInfo.Doubt] = [:]
      for u in pdfs {
        guard let data = try? Data(contentsOf: u) else { continue }
        switch Documents.fit(Evidence(pdf: data), to: p) {
        case .paper: if let n = try? library.attach(data, to: key) { done.append(Attached(name: n, data: data)) }
        case .unknown: if let n = try? library.attach(data, to: key, named: u.lastPathComponent) { done.append(Attached(name: n, data: data)) }
        case .other(let title, let id):
          if let n = try? library.attach(data, to: key, named: u.lastPathComponent) { done.append(Attached(name: n, data: data)); doubts["\(key)/\(n)"] = .init(title: title, id: id) }
        }
      }
      return (done, doubts)
    }) { [weak self] result in
      guard let self, case .success(let (done, doubts)) = result else { return }
      if others.isEmpty { self.attached(done, to: key, doubts: doubts) } else { self.copyIn(others, to: key) { self.attached(done + $0, to: key, doubts: doubts) } }
    }
  }
  /* copied, not read, so a large one is never held in memory */
  func copyIn(_ urls: [URL], to key: String, then: @escaping ([Attached]) -> Void) {
    guard !urls.isEmpty else { return then([]) }
    let total = urls.count, work = notices.begin(.copying, total: total)
    let step = Handed { [weak self] (n: Int) in DispatchQueue.main.async { MainActor.assumeIsolated { self?.notices.progress(work, done: n, total: total) } } }
    onWorker([key], { library -> [Attached] in
      var done: [Attached] = [], names: [String] = []
      for (i, u) in urls.enumerated() {
        if let n = library.freeName(for: u.lastPathComponent, in: key, also: names) {
          names.append(n)
          if (try? FileManager.default.copyItem(at: u, to: library.folder(key).appendingPathComponent(n))) != nil {
            library.adopt(n, in: key); library.wrote(key); done.append(Attached(name: n, from: u))
          }
        }
        step.value(i + 1)
      }
      return done
    }) { [weak self] result in
      self?.notices.end(work)
      if case .success(let done) = result { then(done) }
    }
  }
  /* for its undo and redo: a PDF by its bytes, any other file by where it came from, copied again on a redo, never held
     in memory */
  struct Attached { var name: String; var data: Data? = nil; var from: URL? = nil }
  func attached(_ done: [Attached], to key: String, doubts: [String: LibraryInfo.Doubt]) {
    if !doubts.isEmpty { var i = library.info; i.doubts = (i.doubts ?? [:]).merging(doubts) { $1 }; write(i) }
    reload()
    guard !done.isEmpty, let p = paper(key) else { return }
    let short = Self.short(p)
    notices.say(doubts.isEmpty ? String(localized: "Attached to \(short)")
        : doubts.count == 1 && done.count == 1 ? String(localized: "Attached to \(short), but it looks like another paper")
        : inflected("Attached to \(short), but ^[\(doubts.count) file](inflect: true) look like other papers"))
    guard let um = undoManager else { return }
    um.registerUndo(withTarget: self) { s in
      s.onWorker([key], { library in for d in done { try? library.detach(d.name, from: key) } }) { _ in s.forget(done.map { "\(key)/\($0.name)" }) }
      um.registerUndo(withTarget: s) { s in
        s.onWorker([key], { library in
          done.compactMap { d in d.data.flatMap { data in (try? library.attach(data, to: key, named: d.name)).map { Attached(name: $0, data: data) } } }
        }) { result in
          guard case .success(let again) = result else { return }
          let others = done.compactMap { $0.data == nil ? $0.from : nil }
          if others.isEmpty { s.attached(again, to: key, doubts: doubts) } else { s.copyIn(others, to: key) { s.attached(again + $0, to: key, doubts: doubts) } }
        }
      }
    }
    let pdfs = done.allSatisfy { Documents.isPDF($0.name) }
    um.setActionName(done.count == 1 ? (pdfs ? String(localized: "Attach PDF") : String(localized: "Attach File"))
                     : pdfs ? inflected("Attach ^[\(done.count) PDF file](inflect: true)") : inflected("Attach ^[\(done.count) File](inflect: true)"))
  }
  /* added and not yet looked at: its blue dot */
  func isNew(_ key: String) -> Bool { info.unseen?.contains(key) == true }
  func markNew(_ keys: [String]) {
    let add = keys.filter { !isNew($0) }
    guard !add.isEmpty else { return }
    var i = library.info
    i.unseen = (i.unseen ?? []) + add
    write(i)
    reload()
    completeNames(add, quietly: true)
  }
  func markSeen(_ keys: [String]) {
    guard let unseen = library.info.unseen, unseen.contains(where: { keys.contains($0) || library.paper($0) == nil }) else { return }
    var i = library.info
    let left = unseen.filter { !keys.contains($0) && library.paper($0) != nil }
    i.unseen = left.isEmpty ? nil : left
    write(i)
    reload()
  }
  func retractionSeen(_ key: String) -> Bool { info.retractionsSeen?.contains(key) == true }
  /* as the new dot's, kept with no undo: a paper looked at */
  func seeRetraction(_ key: String) {
    guard paper(key)?.entry["retraction"] != nil, !retractionSeen(key) else { return }
    var i = library.info
    i.retractionsSeen = ((i.retractionsSeen ?? []) + [key]).sorted()
    write(i)
    reload()
  }
  func doubt(_ key: String, _ file: String) -> LibraryInfo.Doubt? { info.doubts?["\(key)/\(file)"] }
  func doubts(of p: Paper) -> [(file: String, doubt: LibraryInfo.Doubt)] { p.files.compactMap { f in doubt(p.key, f).map { (f, $0) } } }
  func forget(_ ids: [String]) {
    guard var d = library.info.doubts, ids.contains(where: { d[$0] != nil }) else { return }
    var i = library.info
    for id in ids { d[id] = nil }
    i.doubts = d.isEmpty ? nil : d
    write(i)
    reload()
  }
  func keepHere(_ key: String, _ file: String) { forget(["\(key)/\(file)"]) }
  /* the file goes to the library's Trash, so it can be put back */
  func addAsNewPaper(_ key: String, _ file: String) {
    let from = url(key, file)
    let out = FileManager.default.temporaryDirectory.appendingPathComponent("papers-\(UUID().uuidString)").appendingPathComponent(file)
    onWorker([key], { library in
      try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
      try FileManager.default.copyItem(at: from, to: out)
      try library.trash(key, file: file)
    }) { [weak self] result in
      guard let self else { return }
      if case .failure(let error) = result { self.notices.fail(String(localized: "Couldn’t add the file as a new paper"), [String(localized: "\(file) could not be moved out: \(error.localizedDescription)")]); return }
      self.forget(["\(key)/\(file)"])
      self.add(Adding(files: [out]))
    }
  }
  /* the papers with DOIs asked of Crossref for retractions once a week for each library */
  func checkRetractions() {
    let checked = UserDefaults.standard.dictionary(forKey: "retractionsChecked") as? [String: Date] ?? [:], place = Library.abbreviate(root)
    if let d = checked[place], Date().timeIntervalSince(d) < 7 * 86400 { return }
    let asked = papers.filter { $0.entry["retraction"] == nil && $0.doi != nil }
    Task {
      let found = await Lookup.retractions(asked.map(\.entry))
      var now = UserDefaults.standard.dictionary(forKey: "retractionsChecked") as? [String: Date] ?? [:]
      now[place] = Date()
      UserDefaults.standard.set(now, forKey: "retractionsChecked")
      var titles: [String] = []
      for (key, notice) in found {
        guard var p = library.paper(key) else { continue }
        p.entry["retraction"] = notice
        write([p])
        titles.append(p.title)
      }
      reload()
      /* in the window's capsule, not as an alert at launch (the HIG: "Avoid showing an alert when your app starts") */
      if !titles.isEmpty { newlyRetracted = found.keys.sorted().filter { library.paper($0) != nil } }
    }
  }

  func merge(_ keys: [String]) {
    let ps = keys.compactMap(paper).sorted { ($0.added.isEmpty ? "9" : $0.added, $0.key) < ($1.added.isEmpty ? "9" : $1.added, $1.key) }
    guard ps.count > 1 else { return }
    let alert = NSAlert()
    alert.messageText = String(localized: "Merge \(ps.count) Papers?")
    alert.informativeText = String(localized: "The other keys are kept as aliases, so a \\cite of them still finds the paper. What is left of the others goes to the Trash.")
    let pick = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 300, height: 26))
    pick.addItems(withTitles: ps.map(\.key))
    alert.accessoryView = pick
    alert.addButton(withTitle: String(localized: "Merge"))
    alert.addButton(withTitle: String(localized: "Cancel"))
    guard alert.runModal() == .alertFirstButtonReturn, let keep = pick.titleOfSelectedItem else { return }
    merge(ps.map(\.key), into: keep)
  }
  func merge(_ keys: [String], into keep: String) {
    let trashedBefore = Set(library.trashed.map(\.id))
    onWorker(nil, { library -> URL? in
      let shot = try? library.snapshot(keys)
      try library.merge(keys, into: keep)
      return shot
    }) { [weak self] result in
      guard let self else { return }
      let shot: URL?
      switch result {
      case .failure(let error): self.notices.fail(String(localized: "Couldn’t merge the papers"), [String(localized: "The papers could not be merged: \(error.localizedDescription)")]); return
      case .success(let s): shot = s
      }
      self.select(keep)
      guard let shot, let um = self.undoManager else { return }
      um.registerUndo(withTarget: self) { s in
        s.onWorker(nil, { library in
          for t in library.trashed where !trashedBefore.contains(t.id) && keys.contains(t.key) { try? library.purge(t) }
          try? library.restore(snapshot: shot, keys)
          for k in keys { library.wrote(k) }
        }) { _ in s.select(keep) }
        s.mergeAgain(keys, into: keep)
      }
      um.setActionName(String(localized: "Merge \(keys.count) Papers"))
    }
  }
  func mergeAgain(_ keys: [String], into keep: String) {
    guard let um = undoManager else { return }
    um.registerUndo(withTarget: self) { s in s.merge(keys, into: keep) }
  }

  /* Find PDF: arXiv, Unpaywall, the landing page; for every paper asked, whatever it holds, since a PDF the same as one
     it has is not attached again */
  func findPDFs(_ keys: [String]) {
    let wanted = keys.compactMap(paper)
    guard !wanted.isEmpty, !findingPDFs else { return }
    let email = Lookup.email()
    findingPDFs = true
    let work = notices.begin(.findingPDFs, total: wanted.count)
    Task {
      var lines: [NoticeBoard.Line] = [], added = 0
      for (i, p) in wanted.enumerated() {
        let r = await Lookup.findPDF(for: p.entry, email: email)
        var got: Bool?   /* nil: none found; false: the same as one it has */
        if let r, case .success(let new) = await onWorker([p.key], { library in
          let had = library.paper(p.key)?.files ?? []
          return !had.contains(try library.attach(r, to: p.key))
        }) { got = new }
        let title = Notices.short(p.title.isEmpty ? p.key : p.title)
        lines.append(.init(got == true ? String(localized: "Found a PDF for “\(title)”")
                           : got == false ? String(localized: "“\(title)” has this PDF already") : String(localized: "No PDF found for “\(title)”"), ok: got != nil))
        if got == true { added += 1 }
        notices.progress(work, done: i + 1, total: wanted.count)
      }
      findingPDFs = false
      reload()
      let found = lines.filter(\.ok).count
      let failed = found == wanted.count ? nil
        : NoticeBoard.Failure(.noPDF, missed: wanted.count - found, of: wanted.count, lines: lines,
                              settings: email == nil && wanted.contains { $0.doi != nil })
      notices.end(work, said: added > 0 ? inflected("Found ^[\(added) PDF file](inflect: true)") : found > 0 ? String(localized: "No new PDF found") : nil, failed: failed)
    }
  }
}
