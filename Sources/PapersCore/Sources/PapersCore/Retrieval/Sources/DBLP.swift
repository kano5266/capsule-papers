/* DBLP's SPARQL endpoint answers a plain request; its search API and its pages sit behind a bot check */
import Foundation

extension Lookup {
  public static func sparql(_ query: String) async -> [[String: String]] {
    guard let d = try? await get(address("https://sparql.dblp.org/sparql", ["query": query])),
          let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
          let rows = (j["results"] as? [String: Any])?["bindings"] as? [[String: Any]] else { return [] }
    return rows.map { $0.compactMapValues { ($0 as? [String: Any])?["value"] as? String } }
  }

  /* by the endpoint's word index (QLever's ql:contains-word), whose words are lowercase and keep their accents: DBLP's
     titles keep their authors' case ("Calibrated Structured Prediction."), a reference's seldom do. A title's words of
     three letters or more and not small ("with" alone held a search 3 s), and none a soft hyphen leaves uncertain
     (Lookup.unbroken). Shortest first, so a title famous enough that longer ones reuse its words comes before them; the
     same title kept. CoRR is arXiv's */
  static func dblpRecords(title: String, least: Int = Same.least) async -> [String] {
    let words = title.lowercased().replacingOccurrences(of: "\\S*\u{AD}\\S*", with: " ", options: .regularExpression)
      .components(separatedBy: CharacterSet.alphanumerics.inverted)
      .filter { $0.count >= 3 && !Titles.small.contains($0) }
    guard Titles.squeezed(title).count >= least, !words.isEmpty else { return [] }
    let rows = await sparql("""
      PREFIX dblp: <https://dblp.org/rdf/schema#> PREFIX ql: <http://qlever.cs.uni-freiburg.de/builtin-functions/>
      SELECT DISTINCT ?r ?t WHERE { ?text ql:contains-word "\(words.joined(separator: " "))" . ?text ql:contains-entity ?t . ?r dblp:title ?t .
      FILTER NOT EXISTS { ?r a dblp:Informal } FILTER NOT EXISTS { ?r dblp:publishedIn "CoRR" } } ORDER BY STRLEN(?t) LIMIT 10
      """)
    return rows.filter { Same.titles($0["t"] ?? "", title, least: least) }.compactMap { $0["r"] }
  }

  static func dblpRecord(_ record: String) async -> [[String: String]] {
    await sparql("""
      PREFIX dblp: <https://dblp.org/rdf/schema#>
      SELECT ?k ?v ?o WHERE {
        { <\(record)> ?p ?v . VALUES (?p ?k) { (dblp:title "title") (dblp:yearOfPublication "year") (dblp:bibtexType "type")
          (dblp:pagination "pages") (dblp:publishedInJournalVolume "volume") (dblp:publishedInJournalVolumeIssue "number") (dblp:doi "doi") } }
        UNION { <\(record)> dblp:publishedAsPartOf/dblp:title ?v . BIND("book" AS ?k) }
        UNION { <\(record)> dblp:publishedInStream/dblp:streamTitle ?v . BIND("stream" AS ?k) }
        UNION { <\(record)> dblp:hasSignature ?s . ?s dblp:signatureOrdinal ?o ; dblp:signatureDblpName ?v . BIND("author" AS ?k) } }
      """)
  }

  /* DBLP writes a number after one of two namesakes' names, a proceedings' title on with its short name, year and place
     (", ICML 2021, 18-24 July 2021, Virtual Event"), a journal's short name after it ("(JMLR)"), an article's number
     before its pages ("70:1-70:53", JMLR's), and the year as the volume of a journal with none (TMLR's) */
  public static func dblpEntry(_ rows: [[String: String]], added: String) -> BibEntry? {
    func one(_ k: String) -> String? { rows.first { $0["k"] == k }?["v"] }
    guard let title = one("title"), let type = one("type")?.components(separatedBy: "#").last?.lowercased() else { return nil }
    var e = BibEntry(type: ["article", "inproceedings", "incollection", "book", "phdthesis", "techreport"].contains(type) ? type : "misc", key: "", fields: [])
    e["title"] = BibTeX.escape(title.hasSuffix(".") ? String(title.dropLast()) : title)
    e["author"] = rows.filter { $0["k"] == "author" }.sorted { Int($0["o"] ?? "") ?? 0 < Int($1["o"] ?? "") ?? 0 }
      .compactMap { $0["v"]?.replacingOccurrences(of: " [0-9]{4}$", with: "", options: .regularExpression) }.map(BibTeX.escape).joined(separator: " and ").nonEmpty
    let book = one("book").map { b in
      (b.range(of: ", [^,]*\\b(19|20)[0-9]{2}\\b", options: .regularExpression).map { String(b[..<$0.lowerBound]) } ?? b)
        .trimmingCharacters(in: CharacterSet(charactersIn: ". ")) }
    let journal = one("stream").map { $0.replacingOccurrences(of: " \\([^)]*\\)$", with: "", options: .regularExpression) }
    switch e.type {
    case "article": e["journal"] = journal.map(BibTeX.escape)
    case "inproceedings", "incollection": e["booktitle"] = (book ?? journal).map(BibTeX.escape)
    default: break
    }
    e["year"] = one("year"); e["volume"] = one("volume") == one("year") ? nil : one("volume"); e["number"] = one("number")
    var pages = pageRange(one("pages"))
    if let p = pages, let r = p.range(of: "^([0-9]+):([0-9]+)--\\1:([0-9]+)$", options: .regularExpression) {
      let parts = p[r].components(separatedBy: CharacterSet(charactersIn: ":-")).filter { !$0.isEmpty }
      if e["number"] == nil { e["number"] = parts[0] }
      pages = "\(parts[1])--\(parts[3])"
    }
    e["pages"] = pages
    e["doi"] = one("doi").flatMap(cleanDOI)?.lowercased()
    e["added"] = added
    return e
  }

  public static func dblpAnswer(_ values: [String: String]) async -> Data? {
    guard let key = values["key"], var e = dblpEntry(await dblpRecord("https://dblp.org/rec/\(key)"), added: "") else { return nil }
    e.key = "dblp"
    return Data(e.text.utf8)
  }
}
