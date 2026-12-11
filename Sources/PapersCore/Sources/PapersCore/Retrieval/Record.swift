import Foundation

extension BibEntry {
  /// The title as text; the key when there is none.
  var plainTitle: String { BibTeX.plain(self["title"] ?? key) }
  public var year: String { self["year"] ?? String((self["date"] ?? "").prefix(4)) }
  /* also where DBLP and Google Scholar write it: a CoRR volume abs/…, a journal "arXiv preprint arXiv:…" */
  public var arXiv: String? {
    let archive = self["archiveprefix"]?.lowercased()
    if let e = self["eprint"], archive == nil || archive == "arxiv", let a = Lookup.cleanArXiv(e) { return a }
    if let d = doi, d.hasPrefix("10.48550/arxiv.") { return Lookup.cleanArXiv(String(d.dropFirst("10.48550/arxiv.".count))) }
    if let u = self["url"], u.lowercased().contains("arxiv.org/") { return Lookup.cleanArXiv(u) }
    let j = (self["journal"] ?? "").lowercased()
    if j == "corr" || j.contains("arxiv") { return Lookup.cleanArXiv((self["volume"] ?? "") + " " + (self["journal"] ?? "")) }
    return nil
  }
  /* Google Scholar and DBLP write a preprint as an @article whose journal is arXiv or CoRR */
  var isPreprint: Bool {
    if ["misc", "unpublished"].contains(type) { return true }
    let j = (self["journal"] ?? "").lowercased()
    return j == "corr" || j.contains("arxiv") || (doi.map(Lookup.isArXivDOI) ?? false) || (self["publisher"] ?? "").lowercased() == "arxiv"
  }
  /* as Zotero cleans it, lowered: a DOI's case does not count */
  public var doi: String? { self["doi"].flatMap(Lookup.cleanDOI)?.lowercased() }
  public var publishedDOI: String? { doi.flatMap { Lookup.isArXivDOI($0) ? nil : $0 } }
}

public enum Titles {
  public static let small: Set<String> = ["a", "an", "the", "on", "of", "in", "for", "to", "and", "with", "from", "by", "at", "via",
                                   "towards", "toward", "is", "are", "do", "does", "can", "what", "how", "why", "when", "into", "beyond"]
  /* as Zotero's duplicates.js */
  public static func squeezed(_ s: String) -> String {
    s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber }
  }
}

public enum Record {
  public static func merge(_ old: BibEntry, with new: BibEntry) -> BibEntry {
    let oldPre = old.isPreprint, newPre = new.isPreprint
    var out = old
    if oldPre && !newPre {
      out = new; out.key = old.key
      keepPreprint(old, in: &out)
      for f in old.fields where !recorded.contains(f.name) { out[f.name] = f.value }
      out["added"] = old["added"] ?? new["added"]
    } else if newPre && !oldPre {
      keepPreprint(new, in: &out)   /* a preprint's CoRR journal would stand for the venue */
    } else {
      for f in new.fields where out[f.name] == nil && f.name != "tags" { out[f.name] = f.value }
    }
    /* Open Graph's abstract is cut short */
    if let cur = out["abstract"], let longest = [old["abstract"], new["abstract"]].compactMap({ $0 }).max(by: { BibTeX.plain($0).count < BibTeX.plain($1).count }),
       BibTeX.plain(longest).count > BibTeX.plain(cur).count + 20 { out["abstract"] = longest }
    return out
  }

  /* BibTeX's and biblatex's fields; any other is the reader's own */
  static let recorded: Set<String> = [
    "title", "subtitle", "author", "editor", "journal", "journaltitle", "booktitle", "year", "month", "date", "volume", "number",
    "issue", "pages", "publisher", "address", "location", "organization", "institution", "school", "series", "edition",
    "howpublished", "type", "chapter", "doi", "isbn", "issn", "url", "eprint", "archiveprefix", "eprinttype", "primaryclass",
    "abstract", "keywords", "language", "note", "retraction",
  ]

  /* Crossref seldom has an abstract */
  private static func keepPreprint(_ pre: BibEntry, in out: inout BibEntry) {
    if out["eprint"] == nil, let a = pre.arXiv {
      out["eprint"] = a; out["archiveprefix"] = out["archiveprefix"] ?? "arXiv"
      out["primaryclass"] = out["primaryclass"] ?? pre["primaryclass"]
    }
    for name in ["abstract", "url"] where out[name] == nil { out[name] = pre[name] }
  }
}
