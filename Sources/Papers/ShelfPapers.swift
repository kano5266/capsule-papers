import AppKit
import UniformTypeIdentifiers
import SwiftUI
import CommonRules
import PapersCore

extension Shelf {
  func starred(_ t: StarTarget) -> Bool {
    switch t {
    case .papers(let keys): !keys.isEmpty && keys.allSatisfy { paper($0)?.starred == true }
    case .people(let ids): !ids.isEmpty && ids.allSatisfy { person($0)?.starred == true }
    }
  }
  func toggleStar(_ t: StarTarget) { setStar(t, !starred(t)) }
  func setStar(_ t: StarTarget, _ on: Bool) {
    let off = !on
    switch t {
    case .papers(let keys):
      let ps = keys.compactMap { library.paper($0) }
      guard !ps.isEmpty else { return }
      edit(off ? "Unstar" : LocalizedStringResource("Star", comment: "verb"), ps) { $0.entry["starred"] = off ? nil : "yes" }
      if !off { markSeen(ps.map(\.key)) }
    case .people(let ids):
      guard !ids.isEmpty else { return }
      change(off ? "Unstar" : LocalizedStringResource("Star", comment: "verb")) { $0.star(people: ids, !off) }
    }
  }
  /* every one with this reading status (nil: none) */
  func reading(_ keys: [String], is r: Reading?) -> Bool {
    !keys.isEmpty && keys.allSatisfy { paper($0)?.reading == r }
  }
  func setReading(_ keys: [String], _ r: Reading?) {
    let ps = keys.compactMap { library.paper($0) }.filter { $0.reading != r }
    guard !ps.isEmpty else { return }
    edit(r == .toRead ? "Mark as To Read" : r == .read ? "Mark as Read" : "Clear Reading Status", ps) { $0.entry["readstatus"] = r?.rawValue }
    if r != nil { markSeen(ps.map(\.key)) }
  }
  func turnReading(_ key: String) {
    guard let p = paper(key) else { return }
    setReading([key], p.reading == nil ? .toRead : p.reading == .toRead ? .read : nil)
  }
  /* for every paper of that venue; empty shows it in full again */
  func setVenueName(_ venue: String, _ short: String?) {
    change("Change Short Name") { i in
      var v = i.venues ?? [:]
      v[venue] = short.map { $0.trimmingCharacters(in: .whitespaces) }
      i.venues = v.isEmpty ? nil : v
    }
  }
  var venueNames: [String: String] { info.venues ?? [:] }

  /* a PDF's original is kept first (Prefs.keepOriginals), on the worker, and the PDF opened once it is: before, the
     reader could write its marks into it (Documents.swift) */
  func open(_ key: String, _ file: String? = nil, cite: ChatCite? = nil) {
    guard let u = opened(key, file) else { return }
    let name = u.lastPathComponent, keep = Prefs.keepOriginals
    onWorker([key], { library in if keep { library.keepOriginal(key, name) } }) { [weak self] _ in
      guard let self else { return }
      if u.pathExtension.lowercased() == "pdf", Prefs.pdfInPapers { self.tabs.open(u, key: key, find: cite == nil ? self.wordsInside(key) : nil, cite: cite); return }
      self.openFile(u)
    }
  }
  /* the words the library's search found only in this paper's text, for its reader to find; nil when there are none */
  private func wordsInside(_ key: String) -> String? {
    guard !searched.words.isEmpty, let p = paper(key) else { return nil }
    let ws = Search.inTextOnly(p, searched.words, also: [p.venueShown(own: venueNames)], inText: searched.inText)
    return ws.isEmpty ? nil : ws.joined(separator: " ")
  }
  func openOriginal(_ key: String, _ file: String) {
    let name = Documents.original(of: file)
    guard paper(key)?.originals.contains(name) == true else { return }
    openFile(url(key, name))
  }
  func setRole(_ key: String, _ file: String, _ role: Documents.Role) {
    onWorker([key], { library in library.setRole(key, file, role) }) { [weak self] result in
      guard let self else { return }
      guard case .success(true) = result else {
        self.notices.fail(role == .paper ? String(localized: "This paper has a paper already.") : String(localized: "This paper has its \(role.label.lowercased()) already."))
        return
      }
      self.forget(["\(key)/\(file)"])
    }
  }
  func openFile(_ u: URL) {
    let ext = u.pathExtension.lowercased()
    let text = ext == "md" || ext == "bib" || UTType(filenameExtension: ext)?.conforms(to: .text) == true
    Shelf.handOver([u], ext == "pdf" ? Prefs.pdfApp : text ? Prefs.textApp : nil, false)
  }
  /* files given to another app: Finder shows them (reveal), or an app opens them; the palette's check records them
     instead, so that nothing comes to the front */
  static var handOver: ([URL], URL?, Bool) -> Void = { urls, app, reveal in
    if reveal { NSWorkspace.shared.activateFileViewerSelecting(urls) }
    else if let app { NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) }
    else { for u in urls { NSWorkspace.shared.open(u) } }
  }
  func opened(_ key: String, _ file: String? = nil) -> URL? {
    guard let p = paper(key) else { return nil }
    return (file ?? p.mainDocument).map { url(key, $0) }
  }

  func reveal(_ key: String, _ file: String? = nil) {
    Shelf.handOver([file.map { url(key, $0) } ?? folder(key)], nil, true)
  }
  func reveal(_ keys: [String]) { Shelf.handOver(keys.map(folder), nil, true) }
  func copyPandoc(_ keys: [String]? = nil) {
    let ks = keys ?? chosen
    guard !ks.isEmpty else { return }
    copy("[" + ks.map { "@" + $0 }.joined(separator: "; ") + "]")
  }
  static func short(_ p: Paper) -> String {
    let who = p.authors.isEmpty ? p.key : p.shortAuthors
    return [who, p.year].filter { !$0.isEmpty }.joined(separator: " ")
  }

  /* nil if saved, else why not; its key stays the folder's */
  func saveEntry(_ key: String, _ text: String) -> String? {
    guard var e = BibTeX.parse(text).first else { return String(localized: "This is not a BibTeX entry: it needs @type{key, field = {value}, …}.") }
    e.key = key
    for f in ["author", "editor"] { if let v = e[f] { e[f] = BibTeX.unmarked(v) } }   /* a pasted front page's marks (Xu*) off, as when a paper comes in */
    guard let p = library.paper(key) else { return String(localized: "The paper is no longer in the library.") }
    return undoable("Edit BibTeX", [key]) {
      do { try writing.save(Paper(entry: e, files: p.files)) } catch { return error.localizedDescription }
      reload()
      return nil
    }
  }

  /* written on the worker. `expecting`: the text the file is to hold still, else it was changed elsewhere and is left
     as it is, as the editor read it before it wrote, now inside the same step of the worker's */
  func saveNote(_ key: String, _ text: String, expecting: String? = nil, then: @escaping @MainActor (NoteKept) -> Void = { _ in }) {
    let file = url(key, Documents.note(key))
    onWorker([key], { library -> NoteKept in
      if let expecting, let now = NoteKept.changed(file, expecting) { return now }
      try library.setNote(text, of: key)
      return .written
    }) { result in
      switch result {
      case .success(let kept): then(kept)
      case .failure(let error): then(.failed(writeFailure(error, file)))
      }
    }
  }

  func cite(_ keys: [String]) -> String { "\\\(Prefs.cite){\(keys.joined(separator: ","))}" }
  func copyCitation(_ keys: [String]? = nil) {
    let ks = keys ?? chosen
    guard !ks.isEmpty else { return }
    copy(cite(ks))
  }
  /* rich text, each title a link, for Keynote, Mail and Slack; plain text, the address at the end, for anything else */
  func copyReference(_ keys: [String]? = nil) {
    let ps = (keys ?? chosen).compactMap { paper($0) }
    guard !ps.isEmpty else { return }
    let rich = NSMutableAttributedString()
    for (i, p) in ps.enumerated() {
      let (a, t, v) = Reference.parts(p, venues: venueNames)
      if i > 0 { rich.append(NSAttributedString(string: "\n")) }
      if !a.isEmpty { rich.append(NSAttributedString(string: Reference.stop(a) + " ")) }
      rich.append(NSAttributedString(string: Reference.stop(t), attributes: Reference.link(p).map { [.link: $0] } ?? [:]))
      if !v.isEmpty { rich.append(NSAttributedString(string: " " + Reference.stop(v))) }
    }
    let pb = NSPasteboard.general
    pb.clearContents()
    let all = NSRange(location: 0, length: rich.length)
    if let rtf = rich.rtf(from: all) { pb.setData(rtf, forType: .rtf) }
    if let html = try? rich.data(from: all, documentAttributes: [.documentType: NSAttributedString.DocumentType.html]) { pb.setData(html, forType: .html) }
    pb.setString(ps.map { Reference.text($0, venues: venueNames) }.joined(separator: "\n"), forType: .string)
  }
  func copyBibTeX(_ keys: [String]? = nil) {
    let entries = (keys ?? chosen).compactMap { paper($0)?.shared }
    if !entries.isEmpty { copy(entries.joined(separator: "\n")) }
  }

  /* copied or dragged out alike: its file for the Finder or Mail, and as text a paper's \cite or a file's path, so a
     file pasted to an agent is its path */
  func pasteboardItem(_ key: String, _ file: String?, text: String?? = .none) -> NSPasteboardItem {
    let p = NSPasteboardItem()
    if let name = file ?? paper(key)?.mainDocument { p.setString(url(key, name).absoluteString, forType: .fileURL) }
    if let t = text ?? (file.map { url(key, $0).path } ?? cite([key])) { p.setString(t, forType: .string) }
    return p
  }
  /* an item a row; the text on the first alone, which a text field pastes */
  func copyRows(_ rows: [(key: String, file: String?)]) {
    guard !rows.isEmpty else { return }
    let text = rows.allSatisfy { $0.file == nil } ? cite(rows.map(\.key))
      : rows.map { r in r.file.map { url(r.key, $0).path } ?? cite([r.key]) }.joined(separator: "\n")
    NSPasteboard.general.clearContents()
    NSPasteboard.general.writeObjects(rows.enumerated().map { i, r in pasteboardItem(r.key, r.file, text: .some(i == 0 ? text : nil)) })
  }
  /* Copy Path (⌥⌘C), as the Finder's Copy as Pathname */
  func copyPaths(_ rows: [(key: String, file: String?)]) {
    guard !rows.isEmpty else { return }
    copy(rows.map { r in (r.file.map { url(r.key, $0) } ?? folder(r.key)).path }.joined(separator: "\n"))
  }

  /* a paper dragged out, as Zotero's: its file for the Finder or Mail, its \cite for a text */
  func dragged(_ p: Paper, _ file: String?) -> NSItemProvider {
    let name = file ?? p.mainDocument
    let provider = name.flatMap { NSItemProvider(contentsOf: url(p.key, $0)) } ?? NSItemProvider()
    provider.suggestedName = name
    provider.registerObject(cite([p.key]) as NSString, visibility: .all)
    return provider
  }
}
