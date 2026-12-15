/* what the last read of a library found, kept by the app outside the library so the next launch shows it at once
   (Library.restore) and then reads only the folders that moved since (Library.verify). Never the truth: a cache that
   cannot be read, of another format or of another folder is a whole read */
import Foundation

public enum LibraryCache {
  public static let format = 2

  /// The file in `folder` keeping the library at `root`.
  public static func file(for root: URL, in folder: URL) -> URL {
    var h: UInt64 = 0xcbf2_9ce4_8422_2325   /* FNV-1a: the same name at every launch, which Hasher's seed is not */
    for b in root.standardizedFileURL.path.utf8 { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
    return folder.appendingPathComponent(String(format: "%016llx.json", h))
  }

  public struct Folder: Codable {
    public var name: String
    public var date: Double?
    var bibDate: Double?, bibSize: Int?
    public var type: String?   /* nil: a stray */
    public var fields: [String]?   /* name, value, name, value, … */
    public var files: [String]
    public var originals: [String]?, marked: [String]?, folders: [String]?
    public var documents: [String]?, documentDates: [Double?]?
  }
  public struct Kept: Codable {
    public var format: Int
    public var root: String
    /* the id of this making of the whole: a line of the log is taken only when it carries it, so a line written for a
       making since replaced is never put on a newer one */
    public var generation: String
    /* the last of the folder watcher's events whose change this holds, and the volume's event database it counts in */
    public var events: UInt64?, volume: String?, checked: Double?
    public var folders: [Folder]
  }
  /// The last of the watcher's events a cache holds the change of, and the volume's event database it counts in.
  public struct Events: Equatable, Sendable {
    public var id: UInt64, volume: String
    /// When every folder was last checked by its date.
    public var checked: Date?
    public init(id: UInt64, volume: String, checked: Date?) { self.id = id; self.volume = volume; self.checked = checked }
  }
  /* a line of the log beside the file: a folder as it now is, or gone, written after a change instead of the whole */
  struct Line: Codable {
    var g: String
    var f: Folder?
    var gone: String?
    var e: UInt64?, v: String?, c: Double?   /* the events this line's write holds, as Kept.events */
  }
  /// The log beside the file `file`: the folders changed since it was made, a line each.
  public static func log(for file: URL) -> URL { file.deletingPathExtension().appendingPathExtension("log") }

  static func folder(_ name: String, _ s: Library.Seen, _ docs: [String: Date?]) -> Folder {
    let names = docs.keys.sorted()
    var f = Folder(name: name, date: s.date?.timeIntervalSinceReferenceDate, bibDate: s.bibDate?.timeIntervalSinceReferenceDate,
                   bibSize: s.bibSize, files: s.paper?.files ?? s.stray?.files ?? [])
    if let p = s.paper {
      f.type = p.entry.type
      f.fields = p.entry.fields.flatMap { [$0.name, $0.value] }
      if !p.originals.isEmpty { f.originals = p.originals }
      if !p.marked.isEmpty { f.marked = p.marked.sorted() }
      if !p.folders.isEmpty { f.folders = p.folders.sorted() }
    }
    if !names.isEmpty { f.documents = names; f.documentDates = names.map { docs[$0]!?.timeIntervalSinceReferenceDate } }
    return f
  }

  public static func data(root: URL, generation: String, events: Events? = nil, seen: [String: Library.Seen], docDates: [String: [String: Date?]]) -> Data? {
    let folders = seen.sorted { $0.key < $1.key }.map { name, s in folder(name, s, docDates[name] ?? [:]) }
    return try? JSONEncoder().encode(Kept(format: format, root: root.standardizedFileURL.path, generation: generation, events: events?.id, volume: events?.volume, checked: events?.checked?.timeIntervalSinceReferenceDate, folders: folders))
  }
  /// The lines for the log: each folder named as it now is, or gone (nil), for the making `generation`.
  public static func lines(generation: String, events: Events? = nil, _ records: [(name: String, seen: Library.Seen?, docs: [String: Date?])]) -> Data {
    let enc = JSONEncoder()
    var out = Data()
    for r in records {
      let line = Line(g: generation, f: r.seen.map { folder(r.name, $0, r.docs) }, gone: r.seen == nil ? r.name : nil)
      if let d = try? enc.encode(line) { out.append(d); out.append(0x0A) }
    }
    /* last, so a write cut short before it leaves the events as they were */
    if let events, let d = try? enc.encode(Line(g: generation, e: events.id, v: events.volume, c: events.checked?.timeIntervalSinceReferenceDate)) { out.append(d); out.append(0x0A) }
    return out
  }

  /// The file and the lines of its log that carry its making's id, applied in order.
  public static func read(_ data: Data, log: Data? = nil, root: URL) -> (seen: [String: Library.Seen], docDates: [String: [String: Date?]], generation: String, events: Events?)? {
    guard var kept = try? JSONDecoder().decode(Kept.self, from: data), kept.format == format, kept.root == root.standardizedFileURL.path else { return nil }
    func date(_ d: Double?) -> Date? { d.map(Date.init(timeIntervalSinceReferenceDate:)) }
    var events = kept.events.flatMap { e in kept.volume.map { Events(id: e, volume: $0, checked: date(kept.checked)) } }
    if let log, !log.isEmpty {
      var at: [String: Int] = [:]
      for (i, f) in kept.folders.enumerated() { at[f.name] = i }
      var gone = Set<String>(), added: [Folder] = []
      let dec = JSONDecoder()
      for raw in log.split(separator: 0x0A) {
        guard let line = try? dec.decode(Line.self, from: Data(raw)), line.g == kept.generation else { continue }   /* a line cut short by a crash is skipped */
        if let e = line.e, let v = line.v { events = Events(id: e, volume: v, checked: date(line.c)); continue }
        if let name = line.gone { gone.insert(name); added.removeAll { $0.name == name }; continue }
        guard let f = line.f else { continue }
        gone.remove(f.name)
        if let i = at[f.name] { kept.folders[i] = f } else if let j = added.firstIndex(where: { $0.name == f.name }) { added[j] = f } else { added.append(f) }
      }
      kept.folders = kept.folders.filter { !gone.contains($0.name) } + added
    }
    var seen: [String: Library.Seen] = [:], docDates: [String: [String: Date?]] = [:]
    seen.reserveCapacity(kept.folders.count)
    for f in kept.folders {
      var s = Library.Seen(date: date(f.date), bibDate: date(f.bibDate), bibSize: f.bibSize)
      if let type = f.type {
        let v = f.fields ?? []
        guard v.count % 2 == 0 else { return nil }
        let fields = stride(from: 0, to: v.count, by: 2).map { BibField(name: v[$0], value: v[$0 + 1]) }
        s.paper = Paper(entry: BibEntry(type: type, key: f.name, fields: fields), files: f.files, originals: f.originals ?? [],
                        marked: Set(f.marked ?? []), folders: Set(f.folders ?? []))
      } else {
        s.stray = Stray(name: f.name, files: f.files)
      }
      if let names = f.documents {
        guard let dates = f.documentDates, dates.count == names.count else { return nil }
        docDates[f.name] = Dictionary(zip(names, dates.map(date)), uniquingKeysWith: { a, _ in a })
      }
      seen[f.name] = s
    }
    return (seen, docDates, kept.generation, events)
  }
}
