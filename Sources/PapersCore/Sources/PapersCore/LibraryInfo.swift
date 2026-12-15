/* what belongs to the library and to no paper; a paper's record is only in its own.bib. Written with its keys in order
   and only when it changes, so two devices write the same file. An export is a copy, never read back, written read-only
   so an editor warns before it is changed; one changed anyway is kept aside before it is written again */
import Foundation
import CommonRules

public struct LibraryInfo: Codable, Equatable {
  public struct Tag: Codable, Equatable {
    public var color: String?   /* one of `colors`, or "none": taken off, not to be given again */
    public var pinned: Bool?
    /* phrases by hand are never written again; `from`, the papers the model wrote them from, so they are written again
       when one leaves the tag; suggest false for a tag no text tells (a project's, a state's) */
    public var phrases: [String]?
    public var byHand: Bool?
    public var from: [String]?
    public var suggest: Bool?
    public init(color: String? = nil, pinned: Bool? = nil, phrases: [String]? = nil, byHand: Bool? = nil, from: [String]? = nil, suggest: Bool? = nil) {
      self.color = color; self.pinned = pinned; self.phrases = phrases; self.byHand = byHand; self.from = from
      self.suggest = suggest
    }
    public var words: Suggest.Words {
      byHand == true ? Suggest.Words(byHand: phrases ?? [], off: suggest == false) : Suggest.Words(written: phrases ?? [], off: suggest == false)
    }
  }
  public struct Export: Codable, Equatable {
    public var tag: String?     /* nil: every paper */
    public var path: String     /* where it is written, ~ for the home folder */
    public init(tag: String?, path: String) { self.tag = tag; self.path = path }
  }
  /* nil: the default's */
  public var name: String?
  public var tags: [String: Tag] = [:]
  public var exports: [Export] = []
  public var venues: [String: String]?   /* short names set by hand, by the venue's name as published */
  /* a dropped file that read as another paper's, by "<key>/<file>", until it is settled */
  public struct Doubt: Codable, Equatable {
    public var title: String?; public var id: String
    public init(title: String?, id: String) { self.title = title; self.id = id }
  }
  public var doubts: [String: Doubt]?
  /* until each is first chosen: a blue dot, as Mail's for unread mail */
  public var unseen: [String]?
  /* by People.parse's id ("nakajima kohei"): a person has no file of their own, so their star is the library's */
  public var starredPeople: [String]?
  /* the papers said not to be a person's, by the person's id */
  public var notTheirs: [String: [String]]?
  /* by the paper's key: never offered to it again */
  public var declined: [String: [String]]?
  public init() {}

  public static let name = "library.json"
  public static var defaultName: String { String(localized: "My Library") }   /* never written */
  public var shownName: String { name ?? Self.defaultName }
  /* in the order a new tag is given them: neighbours far apart */
  public static let colors = ["red", "blue", "green", "orange", "purple", "teal", "yellow", "pink", "indigo", "mint", "brown", "cyan"]

  public static func read(_ root: URL) -> LibraryInfo {
    guard let data = try? Data(contentsOf: root.appendingPathComponent(name)),
          let info = try? JSONDecoder().decode(LibraryInfo.self, from: data) else { return LibraryInfo() }
    return info
  }

  public func write(_ root: URL) throws {
    let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    let data = try enc.encode(self) + Data("\n".utf8)
    let url = root.appendingPathComponent(Self.name)
    if (try? Data(contentsOf: url)) == data { return }
    try data.write(to: url, options: .atomic)
  }

  public func export(for tag: String?) -> Export? { exports.first { $0.tag == tag } }

  /* ---------- the library's tags ---------- */

  /* true if any was new */
  public mutating func register(_ names: [String]) -> Bool {
    var changed = false
    for path in names.flatMap({ TagName.paths(TagName.clean($0)) }) where tags[path] == nil { tags[path] = Tag(); changed = true }
    return changed
  }

  /* a nested tag takes its parent's */
  public mutating func colorNew(_ tags: Set<String>) -> Bool {
    var changed = false
    for t in tags.sorted() where !t.contains("/") && self.tags[t]?.color == nil {
      let used = Dictionary(grouping: self.tags.values.compactMap(\.color), by: { $0 }).mapValues(\.count)
      let pick = Self.colors.min { (used[$0] ?? 0, Self.colors.firstIndex(of: $0)!) < (used[$1] ?? 0, Self.colors.firstIndex(of: $1)!) }!
      self.tags[t, default: Tag()].color = pick
      changed = true
    }
    return changed
  }

  public mutating func star(people ids: [String], _ on: Bool) {
    let now = on ? Set(starredPeople ?? []).union(ids) : Set(starredPeople ?? []).subtracting(ids)
    starredPeople = now.isEmpty ? nil : now.sorted()
  }

  public mutating func notTheirs(_ keys: [String], of id: String) {
    var all = notTheirs ?? [:]
    all[id] = Array(Set(all[id] ?? []).union(keys)).sorted()
    notTheirs = all
  }
  public func isNotTheirs(_ key: String, of id: String) -> Bool { notTheirs?[id]?.contains(key) == true }

  public mutating func decline(_ tag: String, for key: String) {
    var all = declined ?? [:]
    all[key] = Array(Set(all[key] ?? []).union([tag])).sorted()
    declined = all
  }
  public func declined(for key: String) -> Set<String> { Set(declined?[key] ?? []) }

  private var pins: [String] { tags.filter { $0.value.pinned == true }.map(\.key) }
  public var pinnedRows: [(tag: String, inside: [String])] { TagName.pinnedRows(pins, in: Array(tags.keys)) }
  public var pinned: [String] { pinnedRows.map(\.tag) }
  public var pinnedPlaces: [String] { pinnedRows.flatMap { [$0.tag] + $0.inside } }
  /* reached by a pinned row, so not in the Tags group */
  public func pinnedAway(_ t: String) -> Bool { TagName.pinnedAway(t, pins) }

  public func color(of tag: String) -> String? { TagName.color(of: tag) { tags[$0]?.color } }
}

extension Library {
  public func papers(for tag: String?) -> [Paper] {
    guard let tag else { return papers }
    return papers.filter { $0.carries(tag) }
  }

  public static func expand(_ path: String) -> URL { URL(fileURLWithPath: (path as NSString).expandingTildeInPath) }
  public static func abbreviate(_ url: URL) -> String { (url.path as NSString).abbreviatingWithTildeInPath }

  func exportText(_ e: LibraryInfo.Export) -> String {
    let file = Self.expand(e.path).lastPathComponent
    let what = e.tag.map { "the papers tagged \($0)" } ?? "every paper in the library"
    return "% \(file): \(what), written by Capsule Papers from each paper's own .bib.\n"
      + "% Change a paper in Papers or in its own .bib, never here: this file is written again whenever one changes.\n\n"
      + papers(for: e.tag).sorted { $0.key < $1.key }.map(\.shared).joined(separator: "\n")
  }

  /* `known`: a hash of what this device last wrote at each path, to tell a stale export from one changed by hand */
  /* `touching`: only the exports these tags' papers are in, and the whole library's; nil, every one */
  public func writeExports(known: [String: String], touching: Set<String>? = nil) -> (known: [String: String], keptAside: [URL]) {
    var known = known, aside: [URL] = []
    let fm = FileManager.default
    for e in info.exports where touching.map({ t in e.tag.map { tag in t.contains { TagName.within($0, tag) } } ?? true }) ?? true {
      let url = Self.expand(e.path), text = exportText(e)
      if let old = try? String(contentsOf: url, encoding: .utf8) {
        if old == text { known[url.path] = Self.hash(text); continue }
        let ours = known[url.path].map { $0 == Self.hash(old) } ?? old.hasPrefix("% \(url.lastPathComponent): ") && old.contains("written by Capsule Papers")
        if !ours, let kept = try? keepAside(url) { aside.append(kept) }
      }
      guard (try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)) != nil else { continue }
      try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
      guard (try? Data(text.utf8).write(to: url, options: .atomic)) != nil else { continue }
      try? fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
      known[url.path] = Self.hash(text)
    }
    return (known, aside)
  }

  private func keepAside(_ url: URL) throws -> URL {
    let dir = url.deletingLastPathComponent(), base = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
    let day = ZoteroItem.today()
    let dest = dir.appendingPathComponent(Names.free("\(base).edited-\(day).\(ext)", { "\(base).edited-\(day)-\($0).\(ext)" }) {
      FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path)
    })
    try FileManager.default.moveItem(at: url, to: dest)
    try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: dest.path)
    return dest
  }

  /* FNV-1a: Swift's own hash differs between runs */
  public static func hash(_ s: String) -> String {
    var h: UInt64 = 1469598103934665603
    for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
    return String(h, radix: 16)
  }
}
