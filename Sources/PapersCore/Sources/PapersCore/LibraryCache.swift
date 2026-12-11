/* what the last read of a library found, kept by the app outside the library so the next launch shows it at once
   (Library.restore) and then reads only the folders that moved since (Library.verify). Never the truth: a cache that
   cannot be read, of another format or of another folder is a whole read */
import Foundation

public enum LibraryCache {
  public static let format = 1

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
    public var folders: [Folder]
  }

  public static func data(root: URL, seen: [String: Library.Seen], docDates: [String: [String: Date?]]) -> Data? {
    let folders = seen.sorted { $0.key < $1.key }.map { name, s -> Folder in
      let docs = docDates[name] ?? [:], names = docs.keys.sorted()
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
    return try? JSONEncoder().encode(Kept(format: format, root: root.standardizedFileURL.path, folders: folders))
  }

  public static func read(_ data: Data, root: URL) -> (seen: [String: Library.Seen], docDates: [String: [String: Date?]])? {
    guard let kept = try? JSONDecoder().decode(Kept.self, from: data), kept.format == format, kept.root == root.standardizedFileURL.path else { return nil }
    func date(_ d: Double?) -> Date? { d.map(Date.init(timeIntervalSinceReferenceDate:)) }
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
    return (seen, docDates)
  }
}
