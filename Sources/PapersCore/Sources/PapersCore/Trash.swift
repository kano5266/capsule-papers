/* papers/.trash/, never the system's Trash: kept in the library it syncs, and a paper comes back whole on whichever
   device. Its dot keeps it from every list, as no citekey begins with one */
import Foundation

public struct TrashItem: Identifiable, Equatable, Codable {
  public enum Kind: String, Codable { case paper, file, folder }
  public var kind: Kind
  public var key: String          /* the paper's key, or the folder's name */
  public var file: String?
  public var trashed: Date
  public var title: String
  public var id: String = ""      /* the entry's folder in .trash, set as it is read */

  enum CodingKeys: String, CodingKey { case kind, key, file, trashed, title }
}

extension Library {
  public static let trashFolder = ".trash"
  public var trashRoot: URL { root.appendingPathComponent(Self.trashFolder) }

  public var trashed: [TrashItem] {
    let fm = FileManager.default
    let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
    let names = (try? fm.contentsOfDirectory(atPath: trashRoot.path)) ?? []
    return names.compactMap { name -> TrashItem? in
      guard let data = try? Data(contentsOf: trashRoot.appendingPathComponent("\(name)/item.json")),
            var item = try? dec.decode(TrashItem.self, from: data) else { return nil }
      item.id = name
      return item
    }
    .sorted { ($0.trashed, $0.id) > ($1.trashed, $1.id) }
  }

  /* a file deleted before its paper belongs to that deletion of the paper */
  public var trashGroups: [(item: TrashItem, files: [TrashItem])] { Self.groups(trashed) }
  public static func groups(_ all: [TrashItem]) -> [(item: TrashItem, files: [TrashItem])] {
    let papers = all.filter { $0.kind == .paper }
    var under: [String: [TrashItem]] = [:], loose: [TrashItem] = []
    for f in all where f.kind == .file {
      if let p = papers.filter({ $0.key == f.key && $0.trashed >= f.trashed }).min(by: { $0.trashed < $1.trashed }) {
        under[p.id, default: []].append(f)
      } else { loose.append(f) }
    }
    return all.filter { $0.kind != .file || loose.contains($0) }.map { ($0, under[$0.id] ?? []) }
  }

  @discardableResult public func trash(_ key: String, file: String? = nil) throws -> TrashItem {
    if let file, file == "\(key).bib" { throw CocoaError(.fileWriteNoPermission) }
    let title = file ?? paper(key)?.title ?? key
    var item = TrashItem(kind: file == nil ? .paper : .file, key: key, file: file, trashed: Date(), title: title)
    let entry = try toTrash(file.map { folder(key).appendingPathComponent($0) } ?? folder(key), item)
    item.id = entry.lastPathComponent
    /* .assets/ holds the note's pictures */
    if let file, file == Documents.note(key) {
      let pictures = folder(key).appendingPathComponent(".assets")
      if FileManager.default.fileExists(atPath: pictures.path) { try? FileManager.default.moveItem(at: pictures, to: entry.appendingPathComponent(".assets")) }
    }
    if let file, Documents.isPDF(file) {
      let orig = folder(key).appendingPathComponent(Documents.original(of: file))
      if FileManager.default.fileExists(atPath: orig.path) { try? FileManager.default.moveItem(at: orig, to: entry.appendingPathComponent(orig.lastPathComponent)) }
    }
    load()
    wrote(key)
    return item
  }

  @discardableResult public func trashFolder(_ name: String) throws -> TrashItem {
    var item = TrashItem(kind: .folder, key: name, file: nil, trashed: Date(), title: name)
    item.id = try toTrash(root.appendingPathComponent(name), item).lastPathComponent
    load()
    wrote(name)
    return item
  }

  @discardableResult private func toTrash(_ url: URL, _ item: TrashItem) throws -> URL {
    let fm = FileManager.default
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
    let stem = "\(f.string(from: item.trashed))-\(item.key)"
    let name = Names.free(stem, { "\(stem)-\($0)" }) { fm.fileExists(atPath: self.trashRoot.appendingPathComponent($0).path) }
    let entry = trashRoot.appendingPathComponent(name)
    try fm.createDirectory(at: entry, withIntermediateDirectories: true)
    let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    try enc.encode(item).write(to: entry.appendingPathComponent("item.json"), options: .atomic)
    try fm.moveItem(at: url, to: entry.appendingPathComponent(url.lastPathComponent))
    return entry
  }

  /* returns the key it is under now: a paper's may have changed */
  /* `into`: the key a file's paper came back under, when it is restored with it */
  @discardableResult public func restore(_ item: TrashItem, into: String? = nil) throws -> String {
    let fm = FileManager.default
    let entry = trashRoot.appendingPathComponent(item.id)
    load()
    var under = item.key
    switch item.kind {
    case .paper:
      under = papers.contains { $0.key == item.key } || fm.fileExists(atPath: folder(item.key).path) ? uniqueKey(item.key) : item.key
      try fm.moveItem(at: entry.appendingPathComponent(item.key), to: folder(under))
      if under != item.key { try rekey(from: item.key, to: under) }
    case .file:
      if let into { under = into } else if !fm.fileExists(atPath: folder(item.key).path) {
        guard let paper = trashed.first(where: { $0.kind == .paper && $0.key == item.key }) else { throw CocoaError(.fileNoSuchFile) }
        under = try restore(paper)
      }
      let name = item.file ?? ""
      var dest = folder(under).appendingPathComponent(under == item.key ? name : name.replacingOccurrences(of: item.key, with: under))
      if fm.fileExists(atPath: dest.path) {
        dest = dest.deletingPathExtension().appendingPathExtension("restored").appendingPathExtension(dest.pathExtension)
      }
      try fm.moveItem(at: entry.appendingPathComponent(name), to: dest)
      let pictures = entry.appendingPathComponent(".assets"), home = folder(under).appendingPathComponent(".assets")
      if fm.fileExists(atPath: pictures.path) {
        if !fm.fileExists(atPath: home.path) { try? fm.moveItem(at: pictures, to: home) }
        else { for f in (try? fm.contentsOfDirectory(atPath: pictures.path)) ?? [] { let to = home.appendingPathComponent(f); if !fm.fileExists(atPath: to.path) { try? fm.moveItem(at: pictures.appendingPathComponent(f), to: to) } } }
      }
      let orig = entry.appendingPathComponent(Documents.original(of: name))
      if fm.fileExists(atPath: orig.path) {
        let back = dest.deletingLastPathComponent().appendingPathComponent(Documents.original(of: dest.lastPathComponent))
        if !fm.fileExists(atPath: back.path) { try? fm.moveItem(at: orig, to: back) }
      }
    case .folder:
      let name = Names.free(item.key, { "\(item.key) \($0)" }) { fm.fileExists(atPath: self.root.appendingPathComponent($0).path) }
      try fm.moveItem(at: entry.appendingPathComponent(item.key), to: root.appendingPathComponent(name))
      under = name
    }
    try fm.removeItem(at: entry)
    load()
    wrote(under)
    return under
  }

  public func purge(_ item: TrashItem) throws {
    try FileManager.default.removeItem(at: trashRoot.appendingPathComponent(item.id))
  }
  public func emptyTrash() throws {
    for item in trashed { try purge(item) }
  }
  /* as Zotero's Trash empties itself */
  @discardableResult public func emptyOld(days: Double = 30, now: Date = Date()) -> Int {
    let old = trashed.filter { now.timeIntervalSince($0.trashed) > days * 86400 }
    for item in old { try? purge(item) }
    return old.count
  }

  private func rekey(from old: String, to new: String) throws {
    let fm = FileManager.default, dir = folder(new)
    for f in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where f.hasPrefix(old + ".") {
      try fm.moveItem(at: dir.appendingPathComponent(f), to: dir.appendingPathComponent(new + f.dropFirst(old.count)))
    }
    let bib = dir.appendingPathComponent("\(new).bib")
    if let text = try? String(contentsOf: bib, encoding: .utf8), var e = BibTeX.parse(text).first {
      e.key = new
      try Data(e.text.utf8).write(to: bib, options: .atomic)
    }
  }
}
