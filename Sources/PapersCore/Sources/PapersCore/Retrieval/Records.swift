import Foundation

public enum Same {
  /* with fewer letters and digits, another paper's title may be the same */
  public static let least = 12
  /// The least title told by its first author and year as well.
  public static let leastNamed = 4

  public static func titles(_ a: String, _ b: String, least: Int = least) -> Bool { Titles.squeezed(a) == Titles.squeezed(b) && Titles.squeezed(a).count >= least }

  /* a title reworded for publication keeps its words, a cited paper of the same field seldom has so many of them; a
     page's title may carry its site's name after it */
  public static func alike(_ a: String, _ b: String) -> Bool {
    let x = Titles.squeezed(a), y = Titles.squeezed(b)
    if min(x.count, y.count) >= least, x.contains(y) || y.contains(x) { return true }
    func words(_ s: String) -> Set<String> {
      Set(s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).components(separatedBy: CharacterSet.alphanumerics.inverted)
        .filter { $0.count >= 3 && !Titles.small.contains($0) })
    }
    let p = words(a), q = words(b)
    guard min(p.count, q.count) >= 2 else { return false }
    return Double(p.intersection(q).count) >= 0.75 * Double(min(p.count, q.count))
  }

  /* a preprint and its retitled published version measured 0.87; two papers of one field, 0.07 at most */
  public static func abstracts(_ a: String?, _ b: String?) -> Bool {
    func runs(_ s: String?) -> Set<String> {
      let w = BibTeX.plain(s ?? "").folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
      return w.count < 20 ? [] : Set((0..<(w.count - 2)).map { w[$0...($0 + 2)].joined(separator: " ") })
    }
    let p = runs(a), q = runs(b)
    guard !p.isEmpty, !q.isEmpty else { return false }
    return Double(p.intersection(q).count) >= 0.6 * Double(min(p.count, q.count))
  }

  public static func retitled(_ a: BibEntry, _ b: BibEntry) -> Bool {
    alike(a.plainTitle, b.plainTitle) && abstracts(a["abstract"], b["abstract"]) && agree(a, b)
  }

  /* as Zotero's duplicates.js: a conference paper and its journal version stay two; a preprint may come years before */
  static func agree(_ a: BibEntry, _ b: BibEntry) -> Bool {
    if let x = a.publishedDOI, let y = b.publishedDOI, x != y { return false }
    if let x = a.arXiv, let y = b.arXiv, x != y { return false }
    if !a.isPreprint, !b.isPreprint, let x = Int(a.year), let y = Int(b.year), abs(x - y) > 1 { return false }
    func surnames(_ e: BibEntry) -> Set<String> {
      Set(e.names.map { Titles.squeezed(BibTeX.lastName($0)) }.filter { !$0.isEmpty })
    }
    let sa = surnames(a), sb = surnames(b)
    return sa.isEmpty || sb.isEmpty || !sa.isDisjoint(with: sb)
  }

  /* a surname with its particles may be written whole or not ("dos Santos Costa", "Costa"); none on either side counts
     as one */
  public static func author(_ a: String?, _ b: String?) -> Bool {
    guard let x = a.map({ Titles.squeezed(BibTeX.lastName($0)) }), let y = b.map({ Titles.squeezed(BibTeX.lastName($0)) }), !x.isEmpty, !y.isEmpty else { return true }
    return x.contains(y) || y.contains(x)
  }

  static func firstAuthor(_ e: BibEntry) -> String? { BibTeX.names(e["author"] ?? "").first }

  /* the first page's text too, as the title read may be a publisher's banner set larger */
  public static func confirms(_ e: BibEntry, _ r: Evidence) -> Bool {
    let t = BibTeX.plain(e["title"] ?? "")
    if r.title == nil && r.firstPage.isEmpty { return true }
    if let read = r.title, alike(t, read) { return true }
    let s = Titles.squeezed(t)
    return s.count >= least && Titles.squeezed(r.firstPage).contains(s)
  }

  /* one title holding the other, as a title read may carry a line more or less */
  public static func pdf(_ r: Evidence, arXiv: String?, doi: String?, title: String?) -> Bool {
    if let a = arXiv, r.arxiv == a { return true }
    if let doi, r.doi?.lowercased() == doi.lowercased() { return true }
    guard let t = title.map(Titles.squeezed), t.count >= least, let read = r.title.map(Titles.squeezed), read.count >= least else { return false }
    return t.contains(read) || read.contains(t)
  }

  public static func records(_ a: BibEntry, _ b: BibEntry) -> Bool {
    if let p = a.arXiv, p == b.arXiv { return true }
    if let d = a.doi, d == b.doi { return true }
    let t = Titles.squeezed(a.plainTitle)
    return t.count >= least && t == Titles.squeezed(b.plainTitle) && agree(a, b) || retitled(a, b)
  }
}

/* a record given ranks last, as a pasted or exported one is an aggregator's, but keeps its writer's own fields (tags, a
   note of theirs), which no record states */
public enum Rank: Int, Comparable {
  case given, tags, registry, site
  public static func < (a: Rank, b: Rank) -> Bool { a.rawValue < b.rawValue }

  public static func combine(_ records: [(BibEntry, Rank)]) -> BibEntry {
    let ranked = records.sorted { $0.1 > $1.1 }
    var out = ranked.dropFirst().reduce(ranked[0].0) { Record.merge($0, with: $1.0) }
    for (e, r) in ranked where r == .given {
      for f in e.fields where !Record.recorded.contains(f.name) { out[f.name] = f.value }
    }
    return out
  }
}
