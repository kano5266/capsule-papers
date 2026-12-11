import Foundation

extension Lookup {
  /* Open Library puts a book's series at the end of its title ("Pattern Recognition and Machine Learning (Information
     Science and Statistics)"), and dates the edition the ISBN names */
  public static func openLibraryEntry(_ data: Data, isbn: String, added: String) -> BibEntry? {
    guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let b = j["ISBN:\(isbn)"] as? [String: Any],
          var title = b["title"] as? String, !title.isEmpty else { return nil }
    var e = BibEntry(type: "book", key: "", fields: [])
    if let r = title.range(of: "\\s*\\(([^()]+)\\)$", options: .regularExpression) {
      e["series"] = BibTeX.escape(String(title[r]).trimmingCharacters(in: CharacterSet(charactersIn: " ()")))
      title = String(title[..<r.lowerBound])
    }
    if let sub = b["subtitle"] as? String, !sub.isEmpty { title += ": " + sub }
    e["title"] = BibTeX.escape(title)
    let authors = (b["authors"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
    if !authors.isEmpty { e["author"] = authors.map(BibTeX.escape).joined(separator: " and ") }
    e["publisher"] = ((b["publishers"] as? [[String: Any]])?.first?["name"] as? String).map(BibTeX.escape)
    e["year"] = (b["publish_date"] as? String).flatMap { d in d.range(of: "[0-9]{4}", options: .regularExpression).map { String(d[$0]) } }
    e["isbn"] = isbn; e["added"] = added
    return e
  }
}
