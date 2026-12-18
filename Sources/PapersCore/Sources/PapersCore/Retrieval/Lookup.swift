/* only open, documented services are asked: DBLP's search API sits behind a bot check, Semantic Scholar's refuses a
   client with no key, and Zotero's recognizer is private. Each answer is read in Sources/, apart from the asking, so
   the checks read recorded answers */
import Foundation

public enum Lookup {
  public struct Found {
    public var entry: BibEntry; public var preprint: BibEntry? = nil
    public init(entry: BibEntry, preprint: BibEntry? = nil) { self.entry = entry; self.preprint = preprint }
  }

  /* a stated DOI first: it names the version, which a search from the arXiv id might not find */
  public static func find(_ e: Evidence, arXiv: String? = nil, added day: String) async -> Found? {
    if let d = e.doi, e.stated(.doi), !isArXivDOI(d), let f = try? await byDOI(d, added: day) {
      guard let a = arXiv ?? e.arxiv, f.entry["eprint"] == nil,
            let data = try? await get(address("https://export.arxiv.org/api/query", ["id_list": a])),
            let (pre, _) = arxivEntries(data, added: day).first else { return f }
      return Found(entry: Record.merge(pre, with: f.entry))
    }
    if let a = arXiv ?? e.arxiv, let f = try? await byArXiv(a, added: day) { return f }
    if let d = e.doi, let f = try? await byDOI(d, added: day, stated: e.stated(.doi)), e.stated(.doi) || Same.confirms(f.entry, e) { return f }
    if let i = e.isbn, let f = await byISBN(i, added: day), e.stated(.isbn) || Same.confirms(f.entry, e) { return f }
    if let t = e.title { return await byTitle(t, author: e.author, added: day) }
    return nil
  }

  public static func raise(_ e: BibEntry, to v: Venues.Venue?) -> BibEntry {
    guard let v, e.isPreprint else { return e }
    var pub = e
    pub.type = v.journal ? "article" : "inproceedings"
    for f in ["journal", "booktitle", "howpublished", "publisher", "volume", "number", "pages"] { pub[f] = nil }
    if let d = pub["doi"], isArXivDOI(d) { pub["doi"] = nil }
    if (pub["publisher"] ?? "").lowercased() == "arxiv" { pub["publisher"] = nil }
    pub[v.journal ? "journal" : "booktitle"] = BibTeX.escape(v.name)
    pub["year"] = v.year; pub["volume"] = v.volume; pub["publisher"] = v.publisher
    return Record.merge(e, with: pub)
  }


  public static func unidentified(_ r: Evidence, name: String, added day: String) -> BibEntry {
    var e = BibEntry(type: "misc", key: "", fields: [])
    e["title"] = BibTeX.escape(r.title ?? name); e["added"] = day
    return e
  }

  /* Crossref registers most papers' DOIs and keeps the fullest record (a subtitle, a chapter's conference, a
     retraction); doi.org hands the asking to the agency that registered a DOI and answers in CSL-JSON (DataCite's,
     JaLC's), as Zotero asks. A DOI read in a paper's text that Crossref does not know is nearly always a deposit it
     cites, so only a stated one goes to doi.org. raise is off while a published version is looked for, whose hits may
     be the preprint itself */
  public static func byDOI(_ doi: String, added: String, stated: Bool = true, raise: Bool = true) async throws -> Found? {
    if isArXivDOI(doi), let a = cleanArXiv(doi) { return try await byArXiv(a, added: added) }
    let path = doi.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? doi
    let crossref = URL(string: "https://api.crossref.org/works/\(path)")!
    if let d = stated ? try? await get(crossref) : try await get(crossref), let e = crossrefEntry(d, added: added) {
      guard raise, let preprint = crossrefPreprint(d) else { return Found(entry: e) }
      if let of = preprint.first, let pub = try? await byDOI(of, added: added, stated: false, raise: false), !pub.entry.isPreprint { return Found(entry: Record.merge(e, with: pub.entry), preprint: e) }
      return await deposited(e, added: added)
    }
    guard stated, let e = cslEntry(try await get(URL(string: "https://doi.org/\(path)")!, accept: "application/vnd.citationstyles.csl+json"), added: added) else { return nil }
    return raise ? await deposited(e, added: added) : Found(entry: e)
  }

  /* a published record may name no DOI where the deposit's is its only one (ISMIR's are Zenodo's) */
  static func deposited(_ e: BibEntry, added: String) async -> Found {
    guard e.isPreprint, let pub = await published(e, added: added) else { return Found(entry: e) }
    var raised = Record.merge(e, with: pub)
    if raised["doi"] == nil { raised["doi"] = e["doi"] }
    return Found(entry: raised, preprint: e)
  }

  /* the DOI arXiv knows is one an author typed in, so it is kept only when its title is the preprint's; most authors
     never type one in */
  public static func byArXiv(_ id: String, added: String, crossrefAsked: Bool = false) async throws -> Found? {
    let data = try await get(address("https://export.arxiv.org/api/query", ["id_list": id]))
    guard let (pre, doi) = arxivEntries(data, added: added).first else { return nil }
    if let doi, !isArXivDOI(doi), let pub = try? await byDOI(doi, added: added, stated: false), Same.alike(BibTeX.plain(pub.entry["title"] ?? ""), BibTeX.plain(pre["title"] ?? "")) {
      return Found(entry: Record.merge(pre, with: pub.entry))
    }
    if let pub = await published(pre, crossrefAsked: crossrefAsked, added: added) { return Found(entry: Record.merge(pre, with: pub)) }
    return Found(entry: pre)
  }

  /* the nearest year, as a paper may be reprinted (NeRF's ECCV chapter of 2020, in CACM in 2022); DBLP has the venues
     that deposit no DOI (ICML, NeurIPS, ICLR, JMLR, TMLR, USENIX's). The first author and the year are asked of every
     record, so a short title is told too (Same.leastNamed) */
  public static func published(_ pre: BibEntry, crossrefAsked: Bool = false, added: String) async -> BibEntry? {
    let title = BibTeX.plain(pre["title"] ?? "")
    guard let p = Int(pre["year"] ?? "") else { return nil }
    func fits(_ pub: BibEntry) -> Int? {
      func first(_ e: BibEntry) -> String { Same.firstAuthor(e).map { Titles.squeezed(BibTeX.lastName($0)) } ?? "" }
      guard pub.type != "misc", !first(pub).isEmpty, first(pub) == first(pre), let y = Int(pub["year"] ?? ""), (p - 1)...(p + 4) ~= y else { return nil }
      return y
    }
    func nearest(_ found: [(entry: BibEntry, year: Int)]) -> BibEntry? {
      found.min { (abs($0.year - p), $0.year) < (abs($1.year - p), $1.year) }?.entry
    }
    if !crossrefAsked, let data = try? await get(address("https://api.crossref.org/works", ["query.bibliographic": title, "rows": "5", "select": "DOI,title,subtitle"])) {
      var found: [(entry: BibEntry, year: Int)] = []
      for hit in crossrefHits(data) where Same.titles(hit.title, title, least: Same.leastNamed) && !isArXivDOI(hit.doi) {
        if let pub = try? await byDOI(hit.doi, added: added, raise: false)?.entry, let y = fits(pub) { found.append((pub, y)) }
      }
      if let pub = nearest(found) { return pub }
    }
    var found: [(entry: BibEntry, year: Int)] = []
    for r in await dblpRecords(title: title, least: Same.leastNamed) { if let pub = dblpEntry(await dblpRecord(r), added: added), let y = fits(pub) { found.append((pub, y)) } }
    return nearest(found)
  }

  static func byISBN(_ isbn: String, added: String) async -> Found? {
    if let data = try? await get(address("https://api.crossref.org/works", ["filter": "isbn:\(isbn),type:book,type:monograph,type:edited-book,type:reference-book", "rows": "5", "select": "DOI,title"])),
       let hit = crossrefHits(data).first, let f = try? await byDOI(hit.doi, added: added) { return f }
    if let data = try? await get(address("https://openlibrary.org/api/books", ["bibkeys": "ISBN:\(isbn)", "format": "json", "jscmd": "data"])),
       let e = openLibraryEntry(data, isbn: isbn, added: added) { return Found(entry: e) }
    return nil
  }

  /* Crossref asked for works alone, as a famous title's hits are otherwise its figures, its reviews and the papers that
     reuse its words; DBLP has what the other two lack (Raft at USENIX, WGAN at ICML, LSTM, LDA, k-means++) */
  /* Crossref's record first, as the fullest, then arXiv's, then DBLP's, all three asked at once: the wait the slowest
     needed, not their sum; those no longer needed are cancelled as the scope ends */
  static func byTitle(_ given: String, author: String? = nil, added: String) async -> Found? {
    let title = unbroken(given)
    Saving.tell?(nil, .searchingTitles)
    return await Saving.$tell.withValue(nil) {
      async let crossref = titleAtCrossref(title, author: author, added: added)
      async let arxiv = titleAtArXiv(title, author: author, added: added)
      async let dblp = byDBLP(title, author: author, added: added)
      if let f = await crossref { return f }
      if let f = await arxiv { return f }
      return await dblp
    }
  }

  private static func titleAtCrossref(_ title: String, author: String?, added: String) async -> Found? {
    guard let data = try? await get(address("https://api.crossref.org/works", ["query.bibliographic": searchable(title), "rows": "5", "select": "DOI,title,subtitle", "filter": works])) else { return nil }
    for hit in crossrefHits(data) where Same.titles(hit.title, title) {
      if let found = try? await byDOI(hit.doi, added: added), Same.author(Same.firstAuthor(found.entry), author) { return found }
    }
    return nil
  }

  /* a phrase between the words a soft hyphen leaves uncertain */
  private static func titleAtArXiv(_ title: String, author: String?, added: String) async -> Found? {
    let phrases = title.replacingOccurrences(of: "\\S*\u{AD}\\S*", with: "\u{1}", options: .regularExpression).components(separatedBy: "\u{1}")
      .map { $0.replacingOccurrences(of: "[^\\p{L}\\p{N} ]", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    guard !phrases.isEmpty, let data = try? await get(address("https://export.arxiv.org/api/query", ["search_query": phrases.map { "ti:\"\($0)\"" }.joined(separator: " AND "), "max_results": "5"])),
          let hit = arxivEntries(data, added: added).first(where: { Same.titles(BibTeX.plain($0.entry["title"] ?? ""), title) && Same.author(Same.firstAuthor($0.entry), author) })
    else { return nil }
    return try? await byArXiv(hit.entry["eprint"]!, added: added, crossrefAsked: true)
  }

  static func byDBLP(_ title: String, author: String?, added: String) async -> Found? {
    var found: [BibEntry] = []
    for r in await dblpRecords(title: title) {
      if let e = dblpEntry(await dblpRecord(r), added: added), Same.author(Same.firstAuthor(e), author) { found.append(e) }
    }
    guard let e = found.min(by: { ($0.type == "article" ? 0 : 1, Int($0["year"] ?? "") ?? 9999) < ($1.type == "article" ? 0 : 1, Int($1["year"] ?? "") ?? 9999) }) else { return nil }
    if let d = e["doi"], let f = try? await byDOI(d, added: added, stated: false) { return f }
    return Found(entry: e)
  }

  /* a soft hyphen stands where a line ended in a hyphen (ProofCore's CiteFinder.joined): the word is one broken there
     ("expla-nations") or two joined by their own hyphen ("Model-agnostic"); a PDF's text pasted keeps a space after it */
  public static func unbroken(_ s: String) -> String {
    s.replacingOccurrences(of: "(\\p{L})[-\u{2010}]\\s+(\\p{Ll})", with: "$1\u{AD}$2", options: .regularExpression)
  }
  /* for a search that scores each word, as Crossref's: both readings of each */
  static func searchable(_ s: String) -> String {
    guard s.contains("\u{AD}") else { return s }
    return s.components(separatedBy: " ").map { w in
      w.contains("\u{AD}") ? w.replacingOccurrences(of: "\u{AD}", with: "") + " " + w.replacingOccurrences(of: "\u{AD}", with: "-") : w
    }.joined(separator: " ")
  }

  public static let works = ["journal-article", "proceedings-article", "book-chapter", "book", "monograph", "edited-book", "reference-book", "report", "dissertation", "posted-content"]
    .map { "type:" + $0 }.joined(separator: ",")
}

extension String {
  public var nonEmpty: String? { isEmpty ? nil : self }
}
