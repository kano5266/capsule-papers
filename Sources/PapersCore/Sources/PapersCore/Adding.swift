/* one door for every paper added by hand, as for the browser button's saves */
import Foundation

extension Library {
  public enum Added: Equatable {
    case new(String), updated(String), published(String)   /* published: a preprint brought up to its published version */
    /// The library had it already, and its record, its tags and its files came out the same.
    case unchanged(String)
    public var key: String { switch self { case .new(let k), .updated(let k), .published(let k), .unchanged(let k): k } }
  }

  @discardableResult public func add(_ entry: BibEntry, pdf: Data? = nil, tags: [String] = []) throws -> Added {
    load()
    var e = entry
    if e["added"] == nil { e["added"] = ZoteroItem.now() }
    let before = same(as: e)
    let rises = before.map { $0.isPreprint && !Paper(entry: e, files: []).isPreprint } ?? false
    var p = try add(e)
    let more = tags.filter { !p.tags.contains($0) }
    if !more.isEmpty {
      p.tags = p.tags + more
      try save(p)
    }
    if let pdf { try attach(pdf, to: p.key) }
    guard let before else { return .new(p.key) }
    if rises { return .published(p.key) }
    return before.entry == p.entry && pdf == nil ? .unchanged(p.key) : .updated(p.key)
  }

  /* each entry's own key is given up for the library's */
  public func add(bibtex text: String, tags: [String] = []) throws -> [Added] {
    try BibTeX.parse(text).map { try add($0, tags: tags) }
  }
}
