/* ========================================================= Capsule Papers: a Zotero library brought in, once (the
   roadmap's "Zotero's library imported once"). Zotero's database is read from a copy (zotero.sqlite with its
   write-ahead log, so the last changes are in it), never from the file Zotero keeps; nothing of Zotero's is written.
   Each paper is made an entry as the Connector makes one (ZoteroItem: the database's fields have the Connector's
   names), under its Zotero citation key when it has one, since the projects' \cite say it; one the library has already
   is brought up to date, the Zotero key kept as an alias (the entry's ids, biblatex's). Its PDFs become its files (the
   first the original); its notes, Zotero's HTML, its note in Markdown; its annotations, kept by Zotero in its database
   and not in the PDF, are written into the PDF, its original kept as <name>.orig.pdf (Library.keepOriginal), with their
   colours, comments and authors; its tags stay its tags and its collections become nested tags (Parent/Child), the
   library being tags only; Zotero's tag colours become the library's. What is in Zotero's trash is left there. A group
   library holds others' papers too: what is brought in is chosen by library, and in a group, if asked, only the papers
   this Zotero account added. Platform-neutral (SQLite and PDFKit are the iPad's too), for an import there one day.
   ========================================================= */
import Foundation
import PDFKit
import SQLite3
#if canImport(AppKit)
import AppKit
private typealias PlatformColor = NSColor
private typealias PlatformPath = NSBezierPath
#else
import UIKit
private typealias PlatformColor = UIColor
private typealias PlatformPath = UIBezierPath
#endif

public struct ZoteroLibrary: @unchecked Sendable {   /* read once, then only read */
  public struct Source: Identifiable, Hashable {
    public let id: Int
    public let name: String
    public let isGroup: Bool
    public var papers = 0, mine = 0
  }
  public struct Annotation {
    public var type: Int, color: String?, position: [String: Any], text: String?, comment: String?, author: String?
  }
  public struct Attachment {
    public var file: URL?
    public var isPDF: Bool
    public var annotations: [Annotation] = []
  }
  public struct Item {
    public var id: Int, library: Int, type: String, added: String, mine: Bool
    public var fields: [String: String] = [:], creators: [[String: Any]] = [], tags: [String] = [], collections: [String] = []
    public var attachments: [Attachment] = [], notes: [String] = []
  }

  public var sources: [Source] = []
  public var items: [Item] = []
  var tagColors: [String: String] = [:]   /* a tag's name to Zotero's colour, #rrggbb */
  public var account: String?

  /* in the person's own home: a sandboxed app's NSHomeDirectory is its container */
  public static var standard: URL {
    #if os(macOS)
    URL(fileURLWithPath: String(cString: getpwuid(getuid()).pointee.pw_dir)).appendingPathComponent("Zotero")
    #else
    URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Zotero")
    #endif
  }

  /* the library in Zotero's data folder (~/Zotero), read from a copy of its database */
  public static func read(_ dataFolder: URL = standard) throws -> ZoteroLibrary {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("papers-zotero-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }
    for ext in ["", "-wal"] {
      let from = dataFolder.appendingPathComponent("zotero.sqlite" + ext)
      if FileManager.default.fileExists(atPath: from.path) { try FileManager.default.copyItem(at: from, to: tmp.appendingPathComponent("zotero.sqlite" + ext)) }
    }
    var db: OpaquePointer?
    guard sqlite3_open_v2(tmp.appendingPathComponent("zotero.sqlite").path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let db else {
      throw CocoaError(.fileReadCorruptFile)
    }
    defer { sqlite3_close(db) }
    return try read(db, storage: dataFolder.appendingPathComponent("storage"))
  }

  /* each row of a query, its columns as text (nil for NULL) */
  public static func rows(_ db: OpaquePointer, _ sql: String) -> [[String?]] {
    var st: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK, let st else { return [] }
    defer { sqlite3_finalize(st) }
    var out: [[String?]] = []
    while sqlite3_step(st) == SQLITE_ROW {
      out.append((0..<sqlite3_column_count(st)).map { i in sqlite3_column_text(st, i).map { String(cString: $0) } })
    }
    return out
  }

  public static func read(_ db: OpaquePointer, storage: URL) throws -> ZoteroLibrary {
    var z = ZoteroLibrary()
    let me = rows(db, "select value from settings where setting = 'account' and key = 'userID'").first?[0] ?? nil
    z.account = rows(db, "select value from settings where setting = 'account' and key = 'username'").first?[0] ?? nil
    let gone = "select itemID from deletedItems"
    z.sources = rows(db, "select l.libraryID, l.type, g.name from libraries l left join groups g on g.libraryID = l.libraryID order by l.libraryID").compactMap { r in
      guard let id = r[0].flatMap(Int.init) else { return nil }
      return Source(id: id, name: r[1] == "group" ? (r[2] ?? "Group") : "My Library", isGroup: r[1] == "group")
    }

    /* the papers: everything that is not an attachment, a note or an annotation, out of the trash */
    var byID: [Int: Item] = [:]
    for r in rows(db, """
      select i.itemID, i.libraryID, t.typeName, i.dateAdded, g.createdByUserID from items i join itemTypes t using(itemTypeID)
      left join groupItems g using(itemID) where t.typeName not in ('attachment', 'note', 'annotation') and i.itemID not in (\(gone))
      """) {
      guard let id = r[0].flatMap(Int.init), let lib = r[1].flatMap(Int.init) else { continue }
      let group = z.sources.first { $0.id == lib }?.isGroup ?? false
      byID[id] = Item(id: id, library: lib, type: r[2] ?? "document", added: String((r[3] ?? "").prefix(10)), mine: !group || (me != nil && r[4] == me))
    }
    for r in rows(db, "select d.itemID, f.fieldName, v.value from itemData d join fields f using(fieldID) join itemDataValues v using(valueID)") {
      if let id = r[0].flatMap(Int.init), byID[id] != nil, let f = r[1], let v = r[2] { byID[id]!.fields[f] = v }
    }
    for r in rows(db, """
      select ic.itemID, c.firstName, c.lastName, c.fieldMode, ct.creatorType from itemCreators ic join creators c using(creatorID)
      join creatorTypes ct using(creatorTypeID) order by ic.itemID, ic.orderIndex
      """) {
      guard let id = r[0].flatMap(Int.init), byID[id] != nil else { continue }
      let c: [String: Any] = r[3] == "1" ? ["name": r[2] ?? "", "creatorType": r[4] ?? "author"]
        : ["firstName": r[1] ?? "", "lastName": r[2] ?? "", "creatorType": r[4] ?? "author"]
      byID[id]!.creators.append(c)
    }
    /* tags given by hand (type 0); those a translator brought (the publisher's headings) are left, as the Connector does */
    for r in rows(db, "select it.itemID, t.name from itemTags it join tags t using(tagID) where it.type = 0") {
      if let id = r[0].flatMap(Int.init), byID[id] != nil, let t = r[1] { byID[id]!.tags.append(t.replacingOccurrences(of: ",", with: " ")) }
    }
    /* collections as paths: Parent/Child */
    var parent: [Int: (String, Int?)] = [:]
    for r in rows(db, "select collectionID, collectionName, parentCollectionID from collections") {
      if let id = r[0].flatMap(Int.init) { parent[id] = ((r[1] ?? "").replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ",", with: " "), r[2].flatMap(Int.init)) }
    }
    func path(_ id: Int) -> String {
      var names: [String] = [], at: Int? = id, seen = Set<Int>()
      while let c = at, let (name, up) = parent[c], seen.insert(c).inserted { names.insert(name, at: 0); at = up }
      return names.joined(separator: "/")
    }
    for r in rows(db, "select collectionID, itemID from collectionItems") {
      if let c = r[0].flatMap(Int.init), let id = r[1].flatMap(Int.init), byID[id] != nil { byID[id]!.collections.append(path(c)) }
    }

    /* the files: a stored one in storage/<its key>/, a linked one where it lies; annotations by the attachment they mark */
    var attachmentOf: [Int: (item: Int, index: Int)] = [:]
    for r in rows(db, """
      select a.itemID, a.parentItemID, a.linkMode, a.contentType, a.path, i.key from itemAttachments a join items i using(itemID)
      where a.parentItemID is not null and a.itemID not in (\(gone))
      """) {
      guard let id = r[0].flatMap(Int.init), let owner = r[1].flatMap(Int.init), byID[owner] != nil else { continue }
      var file: URL?
      if let p = r[4], let key = r[5] {
        if p.hasPrefix("storage:") { file = storage.appendingPathComponent(key).appendingPathComponent(String(p.dropFirst("storage:".count))) }
        else if p.hasPrefix("/") { file = URL(fileURLWithPath: p) }
      }
      let pdf = (r[3] ?? "") == "application/pdf" || (file?.pathExtension.lowercased() == "pdf")
      attachmentOf[id] = (owner, byID[owner]!.attachments.count)
      byID[owner]!.attachments.append(Attachment(file: file, isPDF: pdf))
    }
    for r in rows(db, """
      select a.parentItemID, a.type, a.color, a.position, a.text, a.comment, a.authorName, u.name from itemAnnotations a
      left join groupItems g using(itemID) left join users u on u.userID = g.createdByUserID where a.itemID not in (\(gone))
      """) {
      guard let att = r[0].flatMap(Int.init), let (owner, i) = attachmentOf[att], let type = r[1].flatMap(Int.init),
            let pos = (r[3].flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) }) as? [String: Any] else { continue }
      byID[owner]!.attachments[i].annotations.append(Annotation(type: type, color: r[2], position: pos, text: r[4], comment: r[5], author: r[6] ?? r[7]))
    }
    for r in rows(db, "select parentItemID, note from itemNotes where parentItemID is not null and itemID not in (\(gone))") {
      if let id = r[0].flatMap(Int.init), byID[id] != nil, let n = r[1] { byID[id]!.notes.append(n) }
    }
    for r in rows(db, "select value from syncedSettings where setting = 'tagColors'") {
      for c in ((r[0].flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) }) as? [[String: Any]]) ?? [] {
        if let n = c["name"] as? String, let col = c["color"] as? String { z.tagColors[n] = col }
      }
    }
    z.items = byID.values.sorted { $0.id < $1.id }
    for i in z.sources.indices {
      z.sources[i].papers = z.items.filter { $0.library == z.sources[i].id }.count
      z.sources[i].mine = z.items.filter { $0.library == z.sources[i].id && $0.mine }.count
    }
    return z
  }
}

public enum ZoteroImport {
  public struct Result: Equatable {
    public var new = 0, merged = 0, pdfs = 0, missing = 0, notes = 0, annotated = 0, annotations = 0
  }

  /* the papers of the libraries chosen (in those listed in `onlyMine`, only the ones this account added) brought in,
     the top collections pinned, Zotero's folders */
  public static func run(_ z: ZoteroLibrary, from libraries: Set<Int>, onlyMine: Set<Int> = [], into library: Library, keepOriginals: Bool = true,
                  progress: (Int, Int) -> Void = { _, _ in }) -> Result {
    var result = Result()
    let chosen = z.items.filter { libraries.contains($0.library) && (!onlyMine.contains($0.library) || $0.mine) }
    var used = Set<String>()
    for (n, item) in chosen.enumerated() {
      progress(n, chosen.count)
      var json: [String: Any] = item.fields
      json["itemType"] = item.type; json["creators"] = item.creators
      var entry = ZoteroItem.entry(json, added: item.added.isEmpty ? ZoteroItem.today() : item.added)
      var paper = Paper(entry: entry, files: []), seen = Set<String>()
      paper.tags = (item.tags + item.collections).filter { !$0.isEmpty && seen.insert($0).inserted }
      entry = paper.entry
      used.formUnion(paper.tags)
      guard let (p, isNew) = try? library.bringIn(entry, key: item.fields["citationKey"]) else { continue }
      if isNew { result.new += 1 } else { result.merged += 1 }
      for a in item.attachments where a.isPDF {
        guard let f = a.file, let data = try? Data(contentsOf: f) else { result.missing += 1; continue }
        guard let name = try? library.attach(data, to: p.key) else { continue }
        result.pdfs += 1
        /* Zotero's marks written into the document, its original kept first (Documents.swift) */
        if !a.annotations.isEmpty, let marked = annotate(data, a.annotations) {
          if keepOriginals { library.keepOriginal(p.key, name) }
          if (try? marked.write(to: library.folder(p.key).appendingPathComponent(name), options: .atomic)) != nil { result.annotated += 1; result.annotations += a.annotations.count }
        }
      }
      for html in item.notes {   /* each once: Zotero's duplicates, made one paper, carry the same note */
        let md = markdown(html), had = (try? String(contentsOf: library.folder(p.key).appendingPathComponent("\(p.key).md"), encoding: .utf8)) ?? ""
        if !md.isEmpty, !had.contains(md), (try? library.note(md, to: p.key)) != nil { result.notes += 1 }
      }
    }
    /* the tags used, nested ones' parents too, in the library's list; Zotero's colours as the library's */
    var info = library.info
    _ = info.register(Array(used))
    for (name, hex) in z.tagColors where used.contains(name) { info.tags[name, default: .init()].color = colorName(hex) }
    for top in Set(chosen.flatMap { $0.collections.compactMap { $0.split(separator: "/").first.map(String.init) } }) { info.tags[top, default: .init()].pinned = true }
    /* the rest coloured now, as the library's window does on opening (Shelf.writeFromPapers), so Welcome shows them so */
    _ = info.colorNew(Set(info.tags.keys.filter { !$0.contains("/") }))
    try? library.save(info)
    library.load()
    progress(chosen.count, chosen.count)
    return result
  }

  /* ---------- Zotero's note, HTML, as Markdown ---------- */

  public static func markdown(_ html: String) -> String {
    var t = html.replacingOccurrences(of: "\r", with: "")
    let rules: [(String, String)] = [
      ("<br\\s*/?>", "\n"), ("<h1[^>]*>", "\n\n# "), ("<h2[^>]*>", "\n\n## "), ("<h3[^>]*>", "\n\n### "), ("<h[4-6][^>]*>", "\n\n#### "),
      ("</h[1-6]>", "\n\n"), ("<li[^>]*>", "\n- "), ("</li>", ""), ("</?(ul|ol)[^>]*>", "\n"), ("<blockquote[^>]*>", "\n\n> "), ("</blockquote>", "\n\n"),
      ("<pre[^>]*>", "\n\n```\n"), ("</pre>", "\n```\n\n"), ("</?(strong|b)>", "**"), ("</?(em|i)>", "*"), ("</?code>", "`"),
      ("<a [^>]*href=\"([^\"]*)\"[^>]*>(.*?)</a>", "[$2]($1)"), ("<p[^>]*>", "\n\n"), ("</p>", "\n\n"), ("</?div[^>]*>", "\n"), ("<[^>]+>", "")]
    for (pattern, with) in rules { t = t.replacingOccurrences(of: pattern, with: with, options: [.regularExpression, .caseInsensitive]) }
    for (e, c) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")] { t = t.replacingOccurrences(of: e, with: c) }
    t = t.replacingOccurrences(of: "[ \\t]+\n", with: "\n", options: .regularExpression)
    t = t.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
    return t.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /* ---------- Zotero's annotations, written into the PDF ---------- */

  /* 1 highlight, 2 note, 3 image, 4 ink, 5 underline, 6 text (Zotero's types); positions are the page's PDF points */
  public static func annotate(_ data: Data, _ list: [ZoteroLibrary.Annotation]) -> Data? {
    guard let doc = PDFDocument(data: data) else { return nil }
    for a in list {
      guard let index = a.position["pageIndex"] as? Int, let page = doc.page(at: index) else { continue }
      let rects = ((a.position["rects"] as? [[Double]]) ?? []).filter { $0.count == 4 }
        .map { CGRect(x: $0[0], y: $0[1], width: $0[2] - $0[0], height: $0[3] - $0[1]) }
      let color = color(a.color ?? "#ffd400")
      var made: PDFAnnotation?
      switch a.type {
      case 1, 5:
        guard let bounds = rects.dropFirst().reduce(rects.first, { $0?.union($1) }) else { continue }
        let m = PDFAnnotation(bounds: bounds, forType: a.type == 1 ? .highlight : .underline, withProperties: nil)
        m.quadrilateralPoints = rects.flatMap { r in
          [CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY)]
            .map { value(CGPoint(x: $0.x - bounds.minX, y: $0.y - bounds.minY)) }
        }
        made = m
      case 2:
        guard let r = rects.first else { continue }
        made = PDFAnnotation(bounds: CGRect(x: r.minX, y: r.minY, width: 22, height: 22), forType: .text, withProperties: nil)
      case 3:
        guard let r = rects.first else { continue }
        made = PDFAnnotation(bounds: r, forType: .square, withProperties: nil)
      case 4:
        let paths = ((a.position["paths"] as? [[Double]]) ?? []).filter { $0.count >= 4 }
        let points = paths.flatMap { p in stride(from: 0, to: p.count - 1, by: 2).map { CGPoint(x: p[$0], y: p[$0 + 1]) } }
        guard let first = points.first else { continue }
        let bounds = points.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }.insetBy(dx: -4, dy: -4)
        let m = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
        for p in paths {
          let path = PlatformPath()
          for i in stride(from: 0, to: p.count - 1, by: 2) {
            let pt = CGPoint(x: p[i] - bounds.minX, y: p[i + 1] - bounds.minY)
            #if canImport(AppKit)
            if i == 0 { path.move(to: pt) } else { path.line(to: pt) }
            #else
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            #endif
          }
          m.add(path)
        }
        let border = PDFBorder(); border.lineWidth = CGFloat(a.position["width"] as? Double ?? 2); m.border = border
        made = m
      case 6:
        guard let r = rects.first else { continue }
        let m = PDFAnnotation(bounds: r, forType: .freeText, withProperties: nil)
        m.font = .systemFont(ofSize: CGFloat(a.position["fontSize"] as? Double ?? 12))
        made = m
      default: continue
      }
      guard let m = made else { continue }
      m.color = color
      let said = a.type == 6 ? (a.comment ?? a.text) : a.comment   /* a text annotation's words, others' comment */
      m.contents = said?.isEmpty == false ? said : nil
      m.userName = a.author
      page.addAnnotation(m)
    }
    return doc.dataRepresentation()
  }

  private static func value(_ p: CGPoint) -> NSValue {
    #if canImport(AppKit)
    NSValue(point: p)
    #else
    NSValue(cgPoint: p)
    #endif
  }

  private static func rgb(_ hex: String) -> (Double, Double, Double)? {
    let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
    guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
    return (Double((v >> 16) & 255) / 255, Double((v >> 8) & 255) / 255, Double(v & 255) / 255)
  }
  private static func color(_ hex: String) -> PlatformColor {
    let (r, g, b) = rgb(hex) ?? (1, 0.83, 0)
    return PlatformColor(red: r, green: g, blue: b, alpha: 1)
  }

  /* Zotero's colours for tags as the library's own names (LibraryInfo.colors): its nine by name, any other by hue */
  static func colorName(_ hex: String) -> String {
    let known = ["ff6666": "red", "ff8c19": "orange", "999999": "brown", "5fb236": "green", "009980": "teal", "2ea8e5": "blue",
                 "576dd9": "indigo", "a28ae5": "purple", "a6507b": "pink"]
    let h = hex.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "#"))
    if let n = known[h] { return n }
    guard let (r, g, b) = rgb(hex) else { return "blue" }
    let mx = max(r, g, b), mn = min(r, g, b)
    guard mx - mn > 0.08 else { return "brown" }
    var hue = mx == r ? (g - b) / (mx - mn) : mx == g ? 2 + (b - r) / (mx - mn) : 4 + (r - g) / (mx - mn)
    hue = (hue * 60).truncatingRemainder(dividingBy: 360); if hue < 0 { hue += 360 }
    let wheel: [(Double, String)] = [(0, "red"), (30, "orange"), (55, "yellow"), (120, "green"), (160, "mint"), (175, "teal"),
                                     (190, "cyan"), (215, "blue"), (240, "indigo"), (275, "purple"), (330, "pink"), (360, "red")]
    return wheel.min { abs($0.0 - hue) < abs($1.0 - hue) }!.1
  }
}

extension Library {
  /* an entry from Zotero: under its Zotero citation key when that is free (a project's \cite says it), else under the
     library's own; a paper the library has already brought up to date, its key kept and the Zotero key written as an
     alias (ids, as biblatex reads it), so a \cite of either still finds it */
  func bringIn(_ entry: BibEntry, key zoteroKey: String?) throws -> (Paper, Bool) {
    load()
    let wanted = zoteroKey.map { $0.replacingOccurrences(of: "[/:\\\\\\s]", with: "-", options: .regularExpression) }.flatMap { $0.isEmpty ? nil : $0 }
    if same(as: entry) != nil {
      var p = try add(entry)
      if let k = zoteroKey, k != p.key {
        let ids = (p.entry["ids"] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if !ids.contains(k) { p.entry["ids"] = (ids + [k]).joined(separator: ", "); try save(p) }
      }
      return (p, false)
    }
    var e = entry   /* identifiers in one form, as add keeps them */
    if let d = e["doi"] { e["doi"] = Lookup.cleanDOI(d) ?? d }
    if let x = e["eprint"], (e["archiveprefix"]?.lowercased() ?? "arxiv") == "arxiv" { e["eprint"] = Lookup.cleanArXiv(x) ?? x }
    if let w = wanted, !papers.contains(where: { $0.key == w }), !FileManager.default.fileExists(atPath: folder(w).path) {
      e.key = w
      try FileManager.default.createDirectory(at: folder(w), withIntermediateDirectories: true)
      let p = Paper(entry: e, files: [])
      try save(p)
      return (p, true)
    }
    return (try add(entry), true)
  }
}
