/* as Zotero's Merge Items. The others' keys go into ids, which biblatex reads as aliases, so an old \cite still finds it */
import Foundation

extension Library {
  /* in the device's own temporary place, not the library, which syncs */
  public func snapshot(_ keys: [String]) throws -> URL {
    let shot = FileManager.default.temporaryDirectory.appendingPathComponent("papers-undo-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: shot, withIntermediateDirectories: true)
    for k in keys where FileManager.default.fileExists(atPath: folder(k).path) {
      try FileManager.default.copyItem(at: folder(k), to: shot.appendingPathComponent(k))
    }
    return shot
  }
  public func restore(snapshot shot: URL, _ keys: [String]) throws {
    let fm = FileManager.default
    for k in keys {
      let copy = shot.appendingPathComponent(k)
      guard fm.fileExists(atPath: copy.path) else { continue }
      if fm.fileExists(atPath: folder(k).path) { try fm.removeItem(at: folder(k)) }
      try fm.copyItem(at: copy, to: folder(k))
    }
    load()
  }

  public func merge(_ keys: [String], into keep: String) throws {
    load()
    guard var kept = paper(keep) else { throw CocoaError(.fileNoSuchFile) }
    let others = keys.filter { $0 != keep }.compactMap(paper)
    var aliases = (kept.entry["ids"] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    var tags = kept.tags, added = kept.added
    for o in others {
      kept.entry = Record.merge(kept.entry, with: o.entry)
      for a in [o.key] + (o.entry["ids"] ?? "").split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) where !a.isEmpty && a != keep && !aliases.contains(a) {
        aliases.append(a)
      }
      tags += o.tags.filter { !tags.contains($0) }
      if !o.added.isEmpty, added.isEmpty || o.added < added { added = o.added }
    }
    kept.entry.key = keep
    kept.entry["ids"] = aliases.isEmpty ? nil : aliases.joined(separator: ", ")
    kept.tags = tags
    if !added.isEmpty { kept.entry["added"] = added }
    try save(kept)

    for o in others {
      let from = folder(o.key)
      for f in o.files {
        let url = from.appendingPathComponent(f)
        if f == Documents.note(o.key) {
          if let text = try? String(contentsOf: url, encoding: .utf8), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { try note(text, to: keep) }
        } else if Documents.isPDF(f), let data = try? Data(contentsOf: url) {
          let name = try attach(data, to: keep)
          let orig = from.appendingPathComponent(Documents.original(of: f)), to = folder(keep).appendingPathComponent(Documents.original(of: name))
          if FileManager.default.fileExists(atPath: orig.path), !FileManager.default.fileExists(atPath: to.path) { try? FileManager.default.moveItem(at: orig, to: to) }
        } else {
          let rest = f.hasPrefix(o.key + ".") ? String(f.dropFirst(o.key.count + 1)) : f
          var to = folder(keep).appendingPathComponent("\(keep).\(rest)")
          if FileManager.default.fileExists(atPath: to.path) { to = folder(keep).appendingPathComponent("\(keep).\(o.key).\(rest)") }
          try? FileManager.default.moveItem(at: url, to: to)
        }
      }
      try trash(o.key)
    }
    load()
    wrote(keep)
  }
}
