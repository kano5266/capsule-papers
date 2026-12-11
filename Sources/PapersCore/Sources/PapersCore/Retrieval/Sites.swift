/* a row of sites.json, read here and nowhere else. A site earns a row only when a case of the benchmark fails without
   one (guards), and a field is added with the first row that needs it. A row's fetches are made by the button in the
   user's browser, as an API a site guards with a check answers only there (OpenReview's refuses a plain request).
   DBLP's record pages carry no tags and sit behind a check, but its SPARQL endpoint answers a plain request: a reader
   of Papers' own. Nothing in a row can set a header, a cookie or a User-Agent */
import Foundation

public struct Site: Decodable {
  public struct Record: Decodable { public var at: String; public var format: String }
  public var id: String
  public var hosts: [String]
  public var match: String
  public var why: String
  public var unless: [String]?
  public var fetch: [String]?
  public var reader: String?
  public var record: Record?
  public var fields: [String: String]?
  public var checked: String
  public var guards: [String]
}

public enum Sites {
  /* the checks and the benchmark load the repository's own */
  public nonisolated(unsafe) static var rows: [Site] = Bundle.main.url(forResource: "sites", withExtension: "json").map(load) ?? []
  public static func load(_ url: URL) -> [Site] { (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([Site].self, from: $0) } ?? [] }

  /* ---------- which site, and what to fetch ---------- */

  public static func site(for u: URL) -> (site: Site, values: [String: String])? {
    guard let host = u.host?.lowercased() else { return nil }
    let s = u.absoluteString
    for row in rows where row.hosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
      guard let r = try? NSRegularExpression(pattern: row.match), let m = r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { continue }
      var values: [String: String] = [:]
      for name in groups(row.match) {
        if let g = Range(m.range(withName: name), in: s) { values[name] = String(s[g]).removingPercentEncoding ?? String(s[g]) }
      }
      return (row, values)
    }
    return nil
  }

  private static func groups(_ pattern: String) -> [String] {
    guard let r = try? NSRegularExpression(pattern: "\\(\\?<([A-Za-z][A-Za-z0-9]*)>") else { return [] }
    return r.matches(in: pattern, range: NSRange(pattern.startIndex..., in: pattern)).compactMap { Range($0.range(at: 1), in: pattern).map { String(pattern[$0]) } }
  }

  public struct Plan: Equatable { public var site: String; public var fetch: [URL]; public var unless: [String] }
  public static func plan(for u: URL) -> Plan? {
    guard let (row, values) = site(for: u) else { return nil }
    let fetch = (row.fetch ?? []).compactMap { t -> URL? in
      var a = t
      for (k, v) in values { a = a.replacingOccurrences(of: "{\(k)}", with: v.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? v) }
      return a.contains("{") ? nil : URL(string: a)
    }
    return fetch.isEmpty ? nil : Plan(site: row.id, fetch: fetch, unless: row.unless ?? [])
  }

  /* ---------- reading what came ---------- */

  public static func answer(_ row: Site, _ values: [String: String]) async -> Data? {
    guard let name = row.reader, let read = readers[name] else { return nil }
    return await read(values)
  }

  public static let readers: [String: @Sendable ([String: String]) async -> Data?] = ["dblp": Lookup.dblpAnswer]

  /* nil for an answer the row cannot read */
  public static func read(_ id: String, answer: Data, address: URL?, added: String) -> (said: Page.Said, own: BibEntry?)? {
    guard let row = rows.first(where: { $0.id == id }) else { return nil }
    let json = try? JSONSerialization.jsonObject(with: answer)
    let fields = row.fields ?? [:]
    func at(_ k: String) -> Any? { json.flatMap { j in fields[k].flatMap { value(j, $0) } } }
    var s = Page.Said(address: address)
    s.title = at("title") as? String
    s.authors = at("authors") as? [String] ?? []
    s.pdf = (at("pdf") as? String).flatMap { URL(string: $0, relativeTo: address)?.absoluteURL }
    s.keywords = Page.keywords(at("keywords") as? [String] ?? (at("keywords") as? String).map { [$0] } ?? [])
    s.abstract = (at("abstract") as? String).flatMap { $0.count > 80 ? $0 : nil }
    var own: BibEntry?
    let text = row.record.flatMap { r in r.at.isEmpty ? String(decoding: answer, as: UTF8.self) : json.flatMap { value($0, r.at) } as? String }
    if row.record?.format == "bibtex", let text, var e = BibTeX.parse(text).first {
      e.key = ""; e["added"] = added
      if e["url"] == nil { e["url"] = address?.absoluteString }
      if e["abstract"] == nil { e["abstract"] = s.abstract.map(BibTeX.escape) }
      if e["keywords"] == nil, !s.keywords.isEmpty { e["keywords"] = s.keywords.map(BibTeX.escape).joined(separator: ", ") }
      s.year = e["year"]
      if s.title == nil { s.title = BibTeX.plain(e.plainTitle).nonEmpty }
      s.doi = s.doi ?? e.publishedDOI; s.arxiv = s.arxiv ?? e.arXiv
      own = e
    }
    guard s.title != nil || own != nil else { return nil }
    return (s, own)
  }

  /* keys and array places by dots; a key ending in ? is passed over where it is missing, as OpenReview's API 2 puts a
     field's value under "value" and its API 1 does not */
  public static func value(_ json: Any, _ path: String) -> Any? {
    var cur: Any? = json
    for part in path.split(separator: ".").map(String.init) {
      let optional = part.hasSuffix("?"), key = optional ? String(part.dropLast()) : part
      if let d = cur as? [String: Any] {
        if let v = d[key] { cur = v } else if !optional { return nil }
      } else if let a = cur as? [Any], let i = Int(key) {
        guard a.indices.contains(i) else { return nil }
        cur = a[i]
      } else if !optional { return nil }
    }
    return cur
  }
}
