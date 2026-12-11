/* a preprint is dated by its first version, as arXiv's own BibTeX is */
import Foundation

extension Lookup {
  public static func arxivEntries(_ data: Data, added: String) -> [(entry: BibEntry, doi: String?)] {
    let p = AtomReader(); let x = XMLParser(data: data); x.delegate = p; x.shouldProcessNamespaces = false; x.parse()
    return p.entries.compactMap { f in
      guard let id = f["id"], let r = id.range(of: arxivPattern, options: .regularExpression) else { return nil }
      var e = BibEntry(type: "misc", key: "", fields: [])
      e["title"] = BibTeX.escape(f["title"] ?? "")
      e["author"] = (f["authors"] ?? "").components(separatedBy: "\u{1}").filter { !$0.isEmpty }.map(BibTeX.escape).joined(separator: " and ")
      e["year"] = (f["published"] ?? "").range(of: "^[0-9]{4}", options: .regularExpression).map { String(f["published"]![$0]) }
      e["eprint"] = String(id[r]); e["archiveprefix"] = "arXiv"; e["primaryclass"] = f["primary"]
      e["url"] = "https://arxiv.org/abs/\(id[r])"
      e["abstract"] = f["summary"].map(BibTeX.escape)
      e["added"] = added
      return (e, f["doi"])
    }
  }
}

private final class AtomReader: NSObject, XMLParserDelegate {
  public var entries: [[String: String]] = []
  private var cur: [String: String]?, text = "", authors: [String] = []
  func parser(_ p: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
    text = ""
    if name == "entry" { cur = [:]; authors = [] }
    if name == "arxiv:primary_category", cur != nil { cur?["primary"] = attributes["term"] }
  }
  func parser(_ p: XMLParser, foundCharacters s: String) { text += s }
  func parser(_ p: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
    guard cur != nil else { return }
    let t = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    switch name {
    case "id", "title", "summary", "published": if cur?[name] == nil { cur?[name] = t }
    case "name": authors.append(t)
    case "arxiv:doi": cur?["doi"] = t
    case "entry": cur?["authors"] = authors.joined(separator: "\u{1}"); entries.append(cur!); cur = nil
    default: break
    }
    text = ""
  }
}
