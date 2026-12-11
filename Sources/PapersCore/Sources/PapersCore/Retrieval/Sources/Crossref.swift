import Foundation

extension Lookup {
  public static func crossrefEntry(_ data: Data, added: String) -> BibEntry? {
    guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let m = root["message"] as? [String: Any], m["DOI"] != nil else { return nil }
    func first(_ k: String) -> String? { (m[k] as? [String])?.first.map(clean) ?? (m[k] as? String).map(clean) }
    var e = BibEntry(type: "misc", key: "", fields: [])
    func web(_ k: String) -> String? { ((m[k] as? [String])?.first ?? (m[k] as? String)).map { BibTeX.fromWeb($0) } }
    e["title"] = crossrefTitle(m).map { BibTeX.fromWeb($0, title: true) }
    e["author"] = people(m["author"] as? [[String: Any]] ?? []); e["editor"] = people(m["editor"] as? [[String: Any]] ?? [])
    /* a chapter's containers are listed series first, the book last */
    let containers = (m["container-title"] as? [String] ?? []).filter { !$0.isEmpty }
    let book = containers.last.map { BibTeX.fromWeb($0) }
    let venue = web("container-title")
    switch m["type"] as? String ?? "" {
    case "journal-article": e.type = "article"; e["journal"] = venue
    case "proceedings-article": e.type = "inproceedings"; e["booktitle"] = book
    case "book", "monograph", "edited-book": e.type = "book"
    case "book-chapter", "book-section", "reference-entry":
      /* Springer deposits an LNCS paper as a chapter whose record names the conference: an event, or a ConferenceInfo
         assertion */
      let assertions = m["assertion"] as? [[String: Any]] ?? []
      let conference = m["event"] != nil || assertions.contains { ($0["group"] as? [String: Any])?["name"] as? String == "ConferenceInfo" }
      e.type = conference ? "inproceedings" : "incollection"; e["booktitle"] = book
    case "report": e.type = "techreport"
    case "dissertation": e.type = "phdthesis"
    default: e.type = "misc"; e["howpublished"] = venue
    }
    for k in ["published-print", "published-online", "published", "issued", "created"] {
      if let y = ((m[k] as? [String: Any])?["date-parts"] as? [[Any]])?.first?.first.flatMap({ "\($0)" }), y.count == 4 { e["year"] = y; break }
    }
    e["volume"] = first("volume"); e["number"] = first("issue")
    e["pages"] = pageRange(first("page"))
    e["publisher"] = web("publisher")
    e["isbn"] = first("ISBN")
    e["doi"] = (m["DOI"] as? String)?.lowercased()
    e["retraction"] = retraction(data)
    e["added"] = added
    return e
  }

  /* posted-content is a preprint a server deposits itself (bioRxiv's, SSRN's, Research Square's); nil for any other
     work */
  static func crossrefPreprint(_ data: Data) -> [String]? {
    guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let m = root["message"] as? [String: Any], m["type"] as? String == "posted-content" else { return nil }
    return ((m["relation"] as? [String: Any])?["is-preprint-of"] as? [[String: Any]] ?? [])
      .filter { $0["id-type"] as? String == "doi" }.compactMap { ($0["id"] as? String).flatMap(cleanDOI) }
  }

  static func crossrefTitle(_ m: [String: Any]) -> String? {
    (m["title"] as? [String])?.first.map { titled($0, subtitle: (m["subtitle"] as? [String])?.first) }
  }

  /* Crossref's updated-by has Retraction Watch's retractions since 2023 */
  public static func retraction(_ data: Data) -> String? {
    guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let m = root["message"] as? [String: Any], let updates = m["updated-by"] as? [[String: Any]] else { return nil }
    guard let r = updates.first(where: { ["retraction", "withdrawal", "removal"].contains(($0["type"] as? String ?? "").lowercased()) }) else { return nil }
    let day = ((r["updated"] as? [String: Any])?["date-time"] as? String).map { String($0.prefix(10)) }
    return [r["DOI"] as? String, day].compactMap { $0 }.joined(separator: ", ").nonEmpty ?? "retracted"
  }

  public static func retractions(_ records: [BibEntry]) async -> [String: String] {
    var out: [String: String] = [:]
    for p in records {
      guard let doi = p.publishedDOI,
            let u = URL(string: "https://api.crossref.org/works/\(doi.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? doi)"),
            let data = try? await get(u) else { continue }
      if let r = retraction(data) { out[p.key] = r }
      try? await Task.sleep(for: .seconds(1))
    }
    return out
  }

  public static func crossrefHits(_ data: Data) -> [(doi: String, title: String)] {
    guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let items = (root["message"] as? [String: Any])?["items"] as? [[String: Any]] else { return [] }
    return items.compactMap { i in
      guard let d = i["DOI"] as? String, let t = crossrefTitle(i) else { return nil }
      return (d.lowercased(), clean(t))
    }
  }
}
