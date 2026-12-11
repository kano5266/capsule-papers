/* a page names its paper in meta tags written for indexers: Highwire's citation_* (Google Scholar asks for them, so
   most publishers write them; bepress's the same with its prefix), Dublin Core, PRISM, schema.org's JSON-LD and Open
   Graph. The page's own record stands where no registry has the paper (NeurIPS, ICML, ICLR). Zotero's Embedded Metadata
   served as a checklist, none of its code taken */
import Foundation

public enum Page {
  public struct Said: Equatable {
    public var title: String?
    public var authors: [String] = []
    public var venue: String?
    public var proceedings = false   /* the venue a conference's, not a journal's */
    public var kind: String?         /* phdthesis, techreport, incollection or book; nil for a paper in a journal or proceedings */
    public var institution: String?
    public var year: String?
    public var volume: String?, number: String?, pages: String?, publisher: String?
    public var doi: String?, arxiv: String?, isbn: String?
    public var pdf: URL?
    public var abstract: String?
    public var keywords: [String] = []   /* the paper's own, as its authors or publisher give them, never its tags */
    public var address: URL?
    public var unconfirmed: Set<Evidence.Id> = []   /* a DOI read in the page's text, its tags stating none */
    public init(title: String? = nil, authors: [String] = [], venue: String? = nil, proceedings: Bool = false,
                kind: String? = nil, institution: String? = nil, year: String? = nil, volume: String? = nil,
                number: String? = nil, pages: String? = nil, publisher: String? = nil, doi: String? = nil,
                arxiv: String? = nil, isbn: String? = nil, pdf: URL? = nil, abstract: String? = nil,
                keywords: [String] = [], address: URL? = nil, unconfirmed: Set<Evidence.Id> = []) {
      self.title = title; self.authors = authors; self.venue = venue; self.proceedings = proceedings; self.kind = kind
      self.institution = institution; self.year = year; self.volume = volume; self.number = number; self.pages = pages
      self.publisher = publisher; self.doi = doi; self.arxiv = arxiv; self.isbn = isbn; self.pdf = pdf
      self.abstract = abstract; self.keywords = keywords; self.address = address; self.unconfirmed = unconfirmed
    }
  }

  /* ---------- the tags of a page's HTML ---------- */

  /* Open Graph writes property=… for name=…; some sites write their tags in the body (DSpace's, at WHO; NDPR's) */
  public static func tags(html: String) -> [(String, String)] {
    let head = String(html.prefix(2_000_000))
    var out: [(String, String)] = HTML.elements(head, "meta").map(HTML.attributes).compactMap { a in
      guard let name = a["name"] ?? a["property"], let content = a["content"] else { return nil }
      return (name, content)
    }
    if let ld = try? NSRegularExpression(pattern: "<script\\b[^>]*type\\s*=\\s*[\"']?application/ld\\+json[^>]*>(.*?)</script>", options: [.caseInsensitive, .dotMatchesLineSeparators]) {
      for m in ld.matches(in: head, range: NSRange(head.startIndex..., in: head)) {
        if let r = Range(m.range(at: 1), in: head) { out.append(("application/ld+json", String(head[r]))) }
      }
    }
    return out
  }

  /* Semantic Scholar's work sits in its @graph after a list of breadcrumbs */
  static func linkedData(_ tags: [(String, String)]) -> [String: Any]? {
    let works: Set<String> = ["ScholarlyArticle", "MedicalScholarlyArticle", "Article", "Chapter", "Book", "Report", "Thesis"]
    func find(_ x: Any) -> [String: Any]? {
      if let d = x as? [String: Any] {
        let t = d["@type"], types = (t as? [String]) ?? [(t as? String) ?? ""]
        if types.contains(where: works.contains) { return d }
        for k in d.keys.sorted() { if let f = find(d[k]!) { return f } }
      }
      if let a = x as? [Any] { for v in a { if let f = find(v) { return f } } }
      return nil
    }
    for (n, v) in tags where n == "application/ld+json" {
      if let j = try? JSONSerialization.jsonObject(with: Data(v.utf8)), let w = find(j) { return w }
    }
    return nil
  }

  /* ---------- what the tags say ---------- */

  /* a page with none of them was built by script, or names no paper */
  public static let titleTags: Set<String> = ["citation_title", "bepress_citation_title", "dc.title", "prism.title"]

  public static func read(_ tags: [(String, String)], address: URL? = nil) -> Said {
    func all(_ names: String...) -> [String] {
      let wanted = Set(names)
      return tags.compactMap { t in
        var n = t.0.lowercased()
        if n.hasPrefix("bepress_") { n.removeFirst("bepress_".count) }
        return wanted.contains(n) ? t.1.trimmingCharacters(in: .whitespacesAndNewlines) : nil
      }.filter { !$0.isEmpty }
    }
    func first(_ names: String...) -> String? {
      for n in names { if let v = all(n).first { return v } }
      return nil
    }
    var s = Said(address: address)
    /* Semantic Scholar's pages name their DOI in the JSON-LD (sameAs, identifier); their tags give a title mangled */
    let ld = linkedData(tags)
    func strings(_ x: Any?) -> [String] {
      if let s = x as? String { return [s] }
      if let a = x as? [Any] { return a.flatMap(strings) }
      if let d = x as? [String: Any] { return strings(d["value"]) + strings(d["@id"]) + strings(d["url"]) }
      return []
    }
    let ldTitle = (ld?["name"] ?? ld?["headline"]) as? String
    let ldAuthors = (ld?["author"]).map { a in ((a as? [Any]) ?? [a]).compactMap { ($0 as? [String: Any])?["name"] as? String ?? $0 as? String } } ?? []
    let ldDOI = (strings(ld?["sameAs"]) + strings(ld?["identifier"]) + strings(ld?["@id"]))
      .filter { $0.lowercased().contains("doi") || $0.hasPrefix("10.") }.lazy.compactMap(Lookup.cleanDOI).first
    s.title = first("citation_title", "dc.title", "prism.title") ?? ldTitle ?? first("og:title")
    s.authors = all("citation_author")
    if s.authors.isEmpty { s.authors = all("dc.creator") }
    if s.authors.isEmpty { s.authors = ldAuthors }
    if let c = first("citation_conference_title", "citation_conference") {
      s.venue = c; s.proceedings = true
    } else if let j = first("citation_journal_title", "prism.publicationname", "citation_inbook_title", "citation_book_title", "dc.source", "dc.relation.ispartof") {
      s.venue = j; s.proceedings = Venues.proceedings(j)
    }
    /* what it is, by the tags, as Zotero's Embedded Metadata reads them */
    if s.venue == nil || !s.proceedings {
      if let u = first("citation_dissertation_institution") ?? (first("citation_dissertation_name") != nil ? first("citation_publisher", "dc.publisher") ?? "" : nil) {
        s.kind = "phdthesis"; s.institution = u.isEmpty ? nil : u
      } else if let i = first("citation_technical_report_institution") {
        s.kind = "techreport"; s.institution = i
      } else if first("citation_journal_title") == nil, let b = first("citation_inbook_title", "citation_book_title") {
        s.kind = "incollection"; s.venue = b
      } else if s.venue == nil, first("citation_isbn") != nil {
        s.kind = "book"
      }
    }
    s.year = (first("citation_publication_date", "citation_date", "citation_year", "prism.publicationdate", "dc.date", "citation_online_date") ?? ld?["datePublished"] as? String)
      .flatMap { d in d.range(of: "(1[89]|20)[0-9]{2}", options: .regularExpression).map { String(d[$0]) } }
    s.volume = first("citation_volume", "prism.volume")
    s.number = first("citation_issue", "prism.number", "citation_technical_report_number")
    if let a = first("citation_firstpage", "prism.startingpage") {
      s.pages = first("citation_lastpage", "prism.endingpage").map { "\(a)--\($0)" } ?? a
    }
    s.publisher = first("citation_publisher", "dc.publisher")
    /* DSpace's and EPrints' pages list a handle, a citation and the DOI, each as a dc.identifier */
    s.doi = ["citation_doi", "prism.doi", "dc.identifier"].lazy.flatMap { all($0) }.compactMap(Lookup.cleanDOI).first ?? ldDOI ?? address.flatMap(Lookup.doi(in:))
    s.arxiv = first("citation_arxiv_id").flatMap(Lookup.cleanArXiv) ?? address.flatMap { Lookup.arxivID(in: $0.absoluteString, strict: true) }
    s.isbn = first("citation_isbn").flatMap { Lookup.cleanISBN($0.components(separatedBy: " (")[0]) }   /* "9789240029200 (electronic version)" */
    s.pdf = first("citation_pdf_url").flatMap { URL(string: $0, relativeTo: address)?.absoluteURL }
    s.abstract = first("citation_abstract", "dc.description", "og:description").flatMap { $0.count > 80 ? $0 : nil }
    s.keywords = keywords(all("citation_keywords", "dc.subject", "prism.keyword"))
    return s
  }

  /* several in one tag split at ";", Highwire's way, never at ",", which a subject may hold (Nature's "Science,
     technology and society") */
  public static func keywords(_ values: [String]) -> [String] {
    var seen = Set<String>()
    return values.flatMap { $0.components(separatedBy: ";") }.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty && $0.count <= 100 && seen.insert($0.lowercased()).inserted }
  }

  /* IEEE's page states its DOI in its text and in no tag */
  public static func reading(_ s: Said, text: String) -> Said {
    guard s.doi == nil, s.arxiv == nil, let d = Lookup.pageDOI(in: text) else { return s }
    var out = s
    out.doi = d; out.unconfirmed.insert(.doi)
    return out
  }


  public static func filled(_ a: Said, from b: Said) -> Said {
    var s = a
    func fill<T>(_ k: WritableKeyPath<Said, T?>) { if s[keyPath: k] == nil { s[keyPath: k] = b[keyPath: k] } }
    fill(\.title); fill(\.venue); fill(\.kind); fill(\.institution); fill(\.year); fill(\.volume); fill(\.number); fill(\.pages)
    fill(\.publisher); fill(\.arxiv); fill(\.isbn); fill(\.pdf); fill(\.abstract); fill(\.address)
    if s.authors.isEmpty { s.authors = b.authors }
    if s.venue == b.venue { s.proceedings = s.proceedings || b.proceedings }
    if s.doi == nil, let d = b.doi { s.doi = d; if b.unconfirmed.contains(.doi) { s.unconfirmed.insert(.doi) } }
    return s
  }

  public static func entry(_ s: Said, added: String) -> BibEntry? {
    guard let title = s.title, !s.authors.isEmpty else { return nil }
    var e = BibEntry(type: s.kind ?? (s.venue == nil ? "misc" : s.proceedings ? "inproceedings" : "article"), key: "", fields: [])
    e["title"] = BibTeX.escape(title)
    e["author"] = s.authors.map(BibTeX.escape).joined(separator: " and ")
    if let v = s.venue { e[s.proceedings || s.kind == "incollection" ? "booktitle" : "journal"] = BibTeX.escape(v) }
    if let i = s.institution { e[s.kind == "phdthesis" ? "school" : "institution"] = BibTeX.escape(i) }
    e["year"] = s.year; e["volume"] = s.volume; e["number"] = s.number; e["pages"] = s.pages
    e["publisher"] = s.publisher.map(BibTeX.escape)
    e["doi"] = s.unconfirmed.contains(.doi) ? nil : s.doi; e["isbn"] = s.isbn   /* a DOI read comes only from its record, once it agrees */
    if let a = s.arxiv { e["eprint"] = a; e["archiveprefix"] = "arXiv" }
    e["url"] = s.address?.absoluteString
    e["abstract"] = s.abstract.map(BibTeX.escape)
    e["keywords"] = s.keywords.isEmpty ? nil : s.keywords.map(BibTeX.escape).joined(separator: ", ")
    e["added"] = added
    return e
  }

  /* ---------- the paper a page names ---------- */

  /* bioRxiv's tags call a preprint an article in a journal named bioRxiv: where the paper found was raised from the
     preprint the page shows, the page's record is that preprint's and gives only what a preprint gives (Record.merge) */
  public static func paper(_ s: Said, own given: BibEntry?, found: Lookup.Found?, added: String) -> Lookup.Found? {
    let own = given ?? entry(s, added: added)
    guard let own else { return found }
    if let found, let pre = found.preprint, Same.records(pre, own) {
      var shown = own
      shown.type = "misc"
      return Lookup.Found(entry: Record.merge(shown, with: found.entry), preprint: pre)
    }
    /* Lookup.find kept a DOI read in the text only as it agreed with the page */
    let byRead = s.unconfirmed.contains(.doi) && found?.entry["doi"]?.lowercased() == s.doi?.lowercased()
    guard let found, byRead || Same.records(found.entry, own) else { return Lookup.Found(entry: own) }
    return Lookup.Found(entry: Rank.combine([(own, given != nil ? .site : .tags), (found.entry, .registry)]))
  }

}
