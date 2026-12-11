/* the tags Zotero's translator finds are the publisher's keywords, or arXiv's subject classes, which the primary class
   says already; never the paper's tags. An arXiv preprint is @misc with eprint, archiveprefix and primaryclass, as
   arXiv's own export writes it; arXiv's DOI is left out, the id saying the same */
import Foundation

public enum ZoteroItem {
  public static func entry(_ item: [String: Any], added: String) -> BibEntry {
    func s(_ k: String) -> String? {
      guard let v = item[k] else { return nil }
      let t = "\(v)".trimmingCharacters(in: .whitespacesAndNewlines)
      return t.isEmpty ? nil : t
    }
    let kind = s("itemType") ?? "document"
    var e = BibEntry(type: "misc", key: "", fields: [])
    let esc = { BibTeX.fromWeb($0) }   /* a translator's text is the web's: entities, <i> and <sub> */

    e["title"] = s("title").map { BibTeX.fromWeb($0, title: true) }
    let creators = item["creators"] as? [[String: Any]] ?? []
    func names(_ role: String) -> String? {
      let list = creators.filter { ($0["creatorType"] as? String ?? "author") == role }.compactMap { c -> String? in
        if let n = c["name"] as? String { return "{\(esc(n))}" }   /* Zotero's one-field creator: an institution */
        let last = (c["lastName"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        let first = (c["firstName"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        if last.isEmpty { return first.isEmpty ? nil : esc(first) }
        return first.isEmpty ? esc(last) : "\(esc(last)), \(esc(first))"
      }
      return list.isEmpty ? nil : list.joined(separator: " and ")
    }
    e["author"] = names("author") ?? names("contributor")
    e["editor"] = names("editor")

    switch kind {
    case "journalArticle", "magazineArticle", "newspaperArticle":
      e.type = "article"; e["journal"] = s("publicationTitle").map(esc)
    case "conferencePaper":
      e.type = "inproceedings"; e["booktitle"] = (s("proceedingsTitle") ?? s("conferenceName") ?? s("publicationTitle")).map(esc)
    case "book":
      e.type = "book"
    case "bookSection":
      e.type = "incollection"; e["booktitle"] = s("bookTitle").map(esc)
    case "thesis":
      e.type = (s("thesisType") ?? "").lowercased().contains("master") ? "mastersthesis" : "phdthesis"; e["school"] = s("university").map(esc)
    case "report":
      e.type = "techreport"; e["institution"] = s("institution").map(esc)
    default:
      e.type = "misc"
    }

    let date = s("date") ?? ""
    e["year"] = date.range(of: "[0-9]{4}", options: .regularExpression).map { String(date[$0]) }
    e["volume"] = s("volume").map(esc)
    e["number"] = (s("issue") ?? (kind == "report" ? s("reportNumber") : nil)).map(esc)
    e["pages"] = s("pages").map { $0.replacingOccurrences(of: "[-\u{2013}\u{2014}]+", with: "--", options: .regularExpression) }
    if e.type != "misc" || kind != "preprint" { e["publisher"] = s("publisher").map(esc) }
    e["isbn"] = s("ISBN")

    /* Zotero writes "arXiv:2309.16598 [stat.ML]" in extra */
    let extra = s("extra") ?? ""
    let arxiv = [extra, s("archiveID") ?? "", s("number") ?? "", s("url") ?? ""].lazy.compactMap { Lookup.arxivID(in: $0, strict: true) }.first
    var primary: String?
    if let r = extra.range(of: "\\[([a-z\\-]+(\\.[A-Za-z\\-]+)?)\\]", options: .regularExpression) { primary = String(extra[r]).trimmingCharacters(in: CharacterSet(charactersIn: "[]")) }
    if let a = arxiv {
      e["eprint"] = a; e["archiveprefix"] = "arXiv"; e["primaryclass"] = primary
      if e.type == "misc" && kind == "preprint" { e["publisher"] = nil }
    }
    if let doi = s("DOI"), !(arxiv != nil && Lookup.isArXivDOI(doi)) { e["doi"] = doi }
    e["url"] = s("url")
    e["abstract"] = s("abstractNote").map(esc)
    if arxiv == nil {
      let found = Page.keywords((item["tags"] as? [[String: Any]] ?? []).compactMap { $0["tag"] as? String })
      e["keywords"] = found.isEmpty ? nil : found.map(esc).joined(separator: ", ")
    }
    e["added"] = added
    return e
  }

  /* to the second in UTC, so papers added the same day keep the order they came in, whatever the time zone */
  public static func now(_ date: Date = Date()) -> String { moment.string(from: date) }
  private static let moment: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f }()
  public static func today(_ date: Date = Date()) -> String { day.string(from: date) }
  private static let day: DateFormatter = {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f
  }()
}
