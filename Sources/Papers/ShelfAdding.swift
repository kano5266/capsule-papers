import AppKit
import SwiftUI
import PapersCore

extension Shelf {
  /* `progress` is told each thing done of how many; cancelled, it stops after the thing in hand, what was added kept */
  func add(text: String, files: [URL], tags: [String], pdfOnAdd: Bool, progress: @escaping (Int, Int) -> Void = { _, _ in }) async -> [AddResult] {
    var out: [AddResult] = [], arrived: [String] = []
    defer { markNew(arrived) }
    /* every material first, a .bib's entries each one, so the count is of papers */
    var given = Material.given(text).map { ($0, "") }
    for url in files where url.pathExtension.lowercased() == "bib" {
      guard let t = try? String(contentsOf: url, encoding: .utf8) else { out.append(AddResult(text: String(localized: "\(url.lastPathComponent) could not be read"), ok: false)); continue }
      let entries = Material.bibtex(t)
      if entries.isEmpty { out.append(AddResult(text: String(localized: "\(url.lastPathComponent) could not be read"), ok: false)) }
      given += entries.map { ($0, url.lastPathComponent) }
    }
    let pdfs = files.filter { $0.pathExtension.lowercased() != "bib" }
    let total = given.count + pdfs.count
    var done = 0
    func step() { done += 1; progress(done, total) }
    progress(0, total)
    let day = ZoteroItem.now()
    let services = Material.Services.live
    /* each a whole sentence, for its translation */
    func said(_ a: Library.Added, from: String? = nil, withPDF: Bool = false) {
      switch a {
      case .new(let k):
        out.append(AddResult(text: from.map { String(localized: "Added \(k) from \($0)") } ?? (withPDF ? String(localized: "Added \(k), with its PDF") : String(localized: "Added \(k)")), ok: true))
        arrived.append(k)
      case .updated(let k):
        out.append(AddResult(text: from.map { String(localized: "Updated \(k) from \($0)") } ?? (withPDF ? String(localized: "Updated \(k), with its PDF") : String(localized: "Updated \(k)")), ok: true))
      case .published(let k):
        let p = library.paper(k), venue = p.flatMap { $0.venueShort(own: venueNames) }
        out.append(AddResult(text: venue.map { String(localized: "Updated \(k) to its \($0) \(p!.year) version") } ?? String(localized: "Updated \(k) to its published version"), ok: true, published: true))
      }
    }
    func take(_ given: PapersCore.Material, from: String) async {
      let taken = await Material.take(given, added: day, services) { e in
        guard pdfOnAdd else { return nil }
        let had = await self.onWorker(nil) { library in library.load(); return library.same(as: e)?.hasPDF ?? false }
        guard case .success(false) = had else { return nil }
        return await Lookup.findPDF(for: e, email: Lookup.email())
      }
      let pdf = taken.pdf
      guard taken.found, let e = taken.entry else {
        if let e = taken.entry, case .success(let a) = await onWorker(nil, { library in try library.add(e, pdf: pdf, tags: tags) }) {
          if case .new(let k) = a { out.append(AddResult(text: String(localized: "Added \(k) from \(from), no details found"), ok: false)); arrived.append(k) }
          else { said(a, from: from) }
        } else { out.append(AddResult(text: String(localized: "Nothing found for \(from)"), ok: false)) }
        return
      }
      switch await onWorker(nil, { library in try library.add(e, pdf: pdf, tags: tags) }) {
      case .success(let a): said(a, withPDF: taken.pdfFound)
      case .failure(let error): out.append(AddResult(text: String(localized: "\(from) could not be added: \(error.localizedDescription)"), ok: false))
      }
    }
    func named(_ m: PapersCore.Material) -> String {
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
    for (m, file) in given {
      if Task.isCancelled { break }
      defer { step() }
      await take(m, from: file.isEmpty ? named(m) : String(localized: "\(named(m)) from \(file)", comment: "a BibTeX entry and the .bib file it came in"))
    }
    for url in pdfs {
      if Task.isCancelled { break }
      defer { step() }
      let name = url.lastPathComponent
      guard let data = try? Data(contentsOf: url) else { out.append(AddResult(text: String(localized: "\(name) could not be read"), ok: false)); continue }
      await take(.file(data, name: name), from: name)
    }
    reload()
    return out
  }

  /// `then`: once it is done, or refused.
  func addDropped(files: [URL], links: [String], then: (() -> Void)? = nil) {
    guard adding == nil else { notice = String(localized: "Papers is still adding the last drop."); then?(); return }
    adding = (0, files.count + links.count)
    let pdfOnAdd = Prefs.pdfOnAdd
    Task {
      let out = await add(text: links.joined(separator: "\n"), files: files, tags: [], pdfOnAdd: pdfOnAdd) { d, t in self.adding = (d, t) }
      adding = nil
      let added = out.filter(\.ok).count
      if out.count == 1, let r = out.first, r.published { say(r.text) } else if added > 0 { say(inflected("Added ^[\(added) paper](inflect: true)")) }
      let missed = out.filter { !$0.ok }.map(\.text)
      if !missed.isEmpty { notice = (missed.count == 1 ? missed[0] : String(localized: "Not everything was found.") + " " + missed.joined(separator: ". ")) + "." }
      then?()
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
    copying = (0, urls.count)
    let total = urls.count
    let step = Handed { [weak self] (n: Int) in DispatchQueue.main.async { MainActor.assumeIsolated { self?.copying = (n, total) } } }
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
      self?.copying = nil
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
    say(doubts.isEmpty ? String(localized: "Attached to \(short)")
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
  func addAsNewPaper(_ key: String, _ file: String) {
    /* a drop still being added would refuse this one, the file already gone; the file goes to the library's Trash, so
       it can be put back */
    guard adding == nil else { notice = String(localized: "Papers is still adding the last drop."); return }
    let from = url(key, file)
    let out = FileManager.default.temporaryDirectory.appendingPathComponent("papers-\(UUID().uuidString)").appendingPathComponent(file)
    onWorker([key], { library in
      try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
      try FileManager.default.copyItem(at: from, to: out)
      try library.trash(key, file: file)
    }) { [weak self] result in
      guard let self else { return }
      if case .failure(let error) = result { self.notice = String(localized: "\(file) could not be moved out: \(error.localizedDescription)"); return }
      self.forget(["\(key)/\(file)"])
      self.addDropped(files: [out], links: [])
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
      /* in the papers' header, not as an alert at launch (the HIG: "Avoid showing an alert when your app starts") */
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
      case .failure(let error): self.notice = String(localized: "The papers could not be merged: \(error.localizedDescription)"); return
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

  /* Find PDF: arXiv, Unpaywall, the landing page */
  func findPDFs(_ keys: [String]) {
    let wanted = keys.compactMap(paper).filter { !$0.hasPDF }
    guard !wanted.isEmpty, finding == nil else { return }
    let email = Lookup.email()
    finding = (0, wanted.count)
    Task {
      var found = 0
      for (i, p) in wanted.enumerated() {
        if let r = await Lookup.findPDF(for: p.entry, email: email), case .success = await onWorker([p.key], { library in try library.attach(r, to: p.key) }) { found += 1 }
        finding = (i + 1, wanted.count)
      }
      finding = nil
      reload()
      if found > 0 { say(inflected("Found ^[\(found) PDF file](inflect: true)")) }
      let hint = email == nil && wanted.contains { $0.doi != nil } ? " " + String(localized: "An email for Unpaywall, in Settings, may find more.") : ""
      if found < wanted.count {
        notice = (wanted.count == 1 ? String(localized: "No PDF was found.") : inflected("PDFs were found for \(found) of ^[\(wanted.count) paper](inflect: true).")) + hint
        noticeSettings = !hint.isEmpty
      }
    }
  }
}
