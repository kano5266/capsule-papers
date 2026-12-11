import Foundation

extension Lookup {
  /* JaLC's records and some of DataCite's give no type */
  public static func cslEntry(_ data: Data, added: String) -> BibEntry? {
    guard let m = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let doi = m["DOI"] as? String else { return nil }
    func raw(_ k: String) -> String? { ((m[k] as? [String])?.first ?? m[k] as? String).map(clean).flatMap { $0.isEmpty ? nil : $0 } }
    func text(_ k: String) -> String? { raw(k).map { BibTeX.fromWeb($0) } }
    guard let title = raw("title") else { return nil }
    var e = BibEntry(type: "misc", key: "", fields: [])
    e["title"] = BibTeX.fromWeb(titled(title, subtitle: raw("subtitle")), title: true)
    e["author"] = people(m["author"] as? [[String: Any]] ?? []); e["editor"] = people(m["editor"] as? [[String: Any]] ?? [])
    let venue = text("container-title")
    switch m["type"] as? String ?? "" {
    case "article-journal", "article-magazine", "article-newspaper", "article": e.type = "article"; e["journal"] = venue
    case "paper-conference": e.type = "inproceedings"; e["booktitle"] = venue ?? text("event-title")
    case "chapter", "entry-encyclopedia", "entry-dictionary": e.type = "incollection"; e["booktitle"] = venue
    case "book": e.type = "book"
    case "thesis": e.type = "phdthesis"; e["school"] = text("publisher")
    case "report": e.type = "techreport"; e["institution"] = text("publisher")
    default: e["howpublished"] = venue
    }
    if let y = ((m["issued"] as? [String: Any])?["date-parts"] as? [[Any]])?.first?.first.map({ "\($0)" }), y.count == 4 { e["year"] = y }
    e["volume"] = text("volume"); e["number"] = text("issue")
    e["pages"] = pageRange(text("page"))
    if !["phdthesis", "techreport"].contains(e.type) { e["publisher"] = text("publisher") }
    e["isbn"] = text("ISBN")
    e["doi"] = doi.lowercased()
    e["added"] = added
    return e
  }
}
