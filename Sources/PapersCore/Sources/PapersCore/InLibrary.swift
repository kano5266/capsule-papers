/* a reference printed in a paper found among the library's papers with no network: a DOI or an arXiv id in its text
   first; else a paper whose title the text holds whole, starting and ending where words do, and whose year or first
   author the text names too. Made once for a library's papers, asked once a reference. */
import Foundation

public final class ReferenceIndex: @unchecked Sendable {
  struct Item { let key: String; let title: [UInt8]; let year: String; let surname: [UInt8] }
  private let items: [Item]
  /// By a title's first eight bytes folded, so a reference is read once, a lookup at each of its letters.
  private var starts: [UInt64: [Int32]] = [:]
  private var dois: [String: Int32] = [:], arxivs: [String: Int32] = [:]
  public var count: Int { items.count }

  public init(_ papers: [Paper]) {
    var items: [Item] = []
    items.reserveCapacity(papers.count)
    for p in papers {
      let t = Self.squeeze(Self.folded(p.title))
      let first = Self.squeeze(Self.folded(Self.surname(p.entry["author"] ?? p.entry["editor"] ?? ""))).bytes
      items.append(Item(key: p.key, title: t.scalars >= Same.least ? t.bytes : [], year: p.year, surname: first))
    }
    self.items = items
    for (i, p) in papers.enumerated() {
      let n = Int32(i)
      if let d = p.publishedDOI { dois[d] = n }
      if let a = p.arXiv { arxivs[a] = n }
      let t = items[i].title
      if !t.isEmpty { starts[Self.start(t, 0), default: []].append(n) }
    }
  }

  /// The key of the library's paper the reference names, if one is.
  public func paper(for reference: String) -> String? {
    if let d = Lookup.cleanDOI(reference)?.lowercased(), let i = dois[d] { return items[Int(i)].key }
    let lower = reference.lowercased()
    let said = Lookup.arxivID(in: reference, strict: true) ?? (lower.contains("arxiv") || lower.contains("corr") ? Lookup.arxivID(in: reference, strict: false) : nil)
    if let a = said, let i = arxivs[a] { return items[Int(i)].key }
    let u = Self.folded(reference)
    var sq: [UInt8] = [], at: [Int32] = [], words: [Range<Int>] = []
    sq.reserveCapacity(u.count); at.reserveCapacity(u.count)
    var open: Int?
    for (j, s) in u.enumerated() {
      if Self.word(s) {
        if open == nil { open = sq.count }
        UTF8.encode(s) { sq.append($0); at.append(Int32(j)) }
      } else if let o = open { words.append(o..<sq.count); open = nil }
    }
    if let o = open { words.append(o..<sq.count) }
    guard sq.count >= 8 else { return nil }
    let years = Self.years(in: reference)
    var best: (item: Int, length: Int)?
    sq.withUnsafeBufferPointer { b in
      for i in 0...(b.count - 8) {
        guard let hits = starts[Self.start(b, i)] else { continue }
        for h in hits {
          let it = items[Int(h)], n = it.title.count
          guard n <= b.count - i, n > best?.length ?? 0,
                it.title.withUnsafeBufferPointer({ memcmp($0.baseAddress!, b.baseAddress! + i, n) == 0 }),
                Self.bounded(u, from: Int(at[i]), to: Int(at[i + n - 1])) else { continue }
          let byYear = !it.year.isEmpty && years.contains(it.year)
          let byName = !it.surname.isEmpty && words.contains { w in w.upperBound <= i && w.count == it.surname.count && b[w].elementsEqual(it.surname) }
            || (it.surname.count >= 6 && Self.holds(b, upTo: i, it.surname))
          if byYear || byName { best = (Int(h), n) }
        }
      }
    }
    return best.map { items[$0.item].key }
  }

  /// A record found elsewhere, by its DOI, its arXiv id or the same title.
  public func paper(for entry: BibEntry) -> String? {
    if let d = entry.publishedDOI, let i = dois[d] { return items[Int(i)].key }
    if let a = entry.arXiv, let i = arxivs[a] { return items[Int(i)].key }
    let t = Self.squeeze(Self.folded(entry.plainTitle))
    guard t.scalars >= Same.least else { return nil }
    return starts[Self.start(t.bytes, 0)]?.first { items[Int($0)].title == t.bytes }.map { items[Int($0)].key }
  }

  /* the first name's surname, its TeX left for squeeze to drop: BibTeX.names and BibTeX.plain cost a third of a second
     at 20,000 papers */
  static func surname(_ authors: String) -> String {
    let first = authors.range(of: " and ", options: .caseInsensitive).map { authors[..<$0.lowerBound] } ?? authors[...]
    if let comma = first.firstIndex(of: ",") { return String(first[..<comma]) }
    return String(first.split(separator: " ").last ?? "")
  }
  /* NFKC first, so a PDF's ligatures (ﬁ) read as their letters */
  static func folded(_ s: String) -> [Unicode.Scalar] {
    Array(s.precomposedStringWithCompatibilityMapping.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).unicodeScalars)
  }
  static func word(_ s: Unicode.Scalar) -> Bool {
    if s.isASCII { let v = s.value; return (48...57).contains(v) || (97...122).contains(v) || (65...90).contains(v) }
    switch s.properties.generalCategory {
    case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber, .letterNumber, .otherNumber: return true
    default: return false
    }
  }
  static func squeeze(_ u: [Unicode.Scalar]) -> (bytes: [UInt8], scalars: Int) {
    var out: [UInt8] = [], n = 0
    for s in u where word(s) { UTF8.encode(s) { out.append($0) }; n += 1 }
    return (out, n)
  }
  private static func start(_ b: [UInt8], _ i: Int) -> UInt64 { b.withUnsafeBufferPointer { start($0, i) } }
  private static func start(_ b: UnsafeBufferPointer<UInt8>, _ i: Int) -> UInt64 { UnsafeRawPointer(b.baseAddress! + i).loadUnaligned(as: UInt64.self) }
  private static func holds(_ b: UnsafeBufferPointer<UInt8>, upTo end: Int, _ w: [UInt8]) -> Bool {
    guard end >= w.count else { return false }
    for i in 0...(end - w.count) where b[i] == w[0] && b[i..<(i + w.count)].elementsEqual(w) { return true }
    return false
  }
  private static func years(in s: String) -> Set<String> {
    guard let re = try? NSRegularExpression(pattern: "(?<![0-9])(?:19|20)[0-9]{2}(?![0-9])") else { return [] }
    let ns = s as NSString
    return Set(re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) })
  }
  private static func hyphen(_ s: Unicode.Scalar) -> Bool { s == "-" || s == "\u{2010}" || s == "\u{2011}" }
  /// Whether the scalars first...last stand as words of their own: no letter joined to either end, nor a hyphen joining
  /// a word to it ("Deep Learning-Based").
  static func bounded(_ u: [Unicode.Scalar], from first: Int, to last: Int) -> Bool {
    var j = first - 1
    while j >= 0, u[j].properties.isWhitespace { j -= 1 }
    if j >= 0 {
      if word(u[j]) { return false }
      if hyphen(u[j]), j > 0, word(u[j - 1]) { return false }
    }
    var k = last + 1
    while k < u.count, u[k].properties.isWhitespace { k += 1 }
    if k < u.count {
      if word(u[k]) { return false }
      if hyphen(u[k]) {
        var m = k + 1
        while m < u.count, u[m].properties.isWhitespace { m += 1 }
        if m < u.count, word(u[m]) { return false }
      }
    }
    return true
  }
}

/* a person as a paper's first page gathers them: People's own, the surname and every given name. A name given by
   initials alone, on the page or in the library ("Wang, J."), also stands for the names it may be, and its papers count
   only when they share a coauthor with the paper read: a common name by its initials gathers strangers */
public struct PeopleByName {
  private var byFamily: [String: [Int]] = [:]
  public let people: [Person]
  public init(_ people: [Person]) {
    self.people = people
    for (i, p) in people.enumerated() where !p.family.isEmpty { byFamily[p.family, default: []].append(i) }
  }
  /// The people a name of a record stands for, and their papers that count. `coauthors`: the record's other names, as
  /// ids; `authors`: a paper's names, as ids, by its key.
  public func papers(for name: People.Name, coauthors: Set<String>, authors: (String) -> Set<String>) -> (people: [Person], keys: Set<String>) {
    var found: [Person] = [], keys = Set<String>()
    for p in (byFamily[name.family] ?? []).map({ people[$0] }) {
      let exact = p.id == name.id
      guard exact || ((People.initialsOnly(name.given) || People.initialsOnly(p.given)) && People.mayBeOne(p.given, name.given)) else { continue }
      let counted = exact && !People.initialsOnly(name.given) ? p.papers : p.papers.filter { !authors($0).isDisjoint(with: coauthors) }
      guard !counted.isEmpty else { continue }
      found.append(p)
      keys.formUnion(counted)
    }
    return (found, keys)
  }
}

extension ReferenceIndex {
  /// Whether a reference holds a title whole, starting and ending where its words do.
  public static func holds(_ reference: String, title: String, least: Int = Same.least) -> Bool {
    let t = squeeze(folded(title))
    guard t.scalars >= least else { return false }
    let u = folded(reference)
    var sq: [UInt8] = [], at: [Int] = []
    for (j, s) in u.enumerated() where word(s) { UTF8.encode(s) { sq.append($0); at.append(j) } }
    let n = t.bytes.count
    guard sq.count >= n else { return false }
    for i in 0...(sq.count - n) where sq[i] == t.bytes[0] && sq[i..<(i + n)].elementsEqual(t.bytes) {
      if bounded(u, from: at[i], to: at[i + n - 1]) { return true }
    }
    return false
  }
  /// What a reference prints as its title, for the services that search by title: in quotes, else after its year
  /// ("2020. Title. In"), else its first sentence of `fewest` words or more that is no list of names and names no
  /// publisher ("Cambridge University Press"). A label before the reference ("[35]", "[Kim et al., 2014]", "41.") and a
  /// year after its title ("Title, 2020.") are not the title's.
  public static func printedTitle(_ reference: String, fewest: Int = 3) -> String? {
    let t = reference.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
      .replacingOccurrences(of: "^ ?(?:\\[[^\\]]{1,80}\\]|\\(?[0-9]{1,4}[.)]) ", with: "", options: .regularExpression)
    if let r = t.range(of: "[“\"]([^”\"]{12,})[”\"]", options: .regularExpression) {
      return String(t[r]).trimmingCharacters(in: CharacterSet(charactersIn: "“”\" ,."))
    }
    func sentences(_ s: Substring) -> [String] {
      s.components(separatedBy: ". ").flatMap { $0.components(separatedBy: "? ") }
        .map { $0.replacingOccurrences(of: ", (?:19|20)[0-9]{2}[a-z]?\\.?$", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
    }
    if let r = t.range(of: "(?<![0-9])(?:19|20)[0-9]{2}[a-z]?[.)]+ ", options: .regularExpression),
       let first = sentences(t[r.upperBound...]).first, first.split(separator: " ").count >= fewest { return first }
    func names(_ s: String) -> Bool {
      let words = s.split(separator: " ").filter { !["and", "&", "et", "al", "al.", "van", "von", "der", "den", "de", "da", "di", "du", "le", "la", "del", "dos"].contains($0) }
      return (s.contains(",") || s.contains(" and ") || s.contains(" & ")) && words.allSatisfy { $0.first?.isUppercase == true }
    }
    func publisher(_ s: String) -> Bool { s.range(of: "\\b(?:Press|Publishers)\\b", options: [.regularExpression, .caseInsensitive]) != nil }
    return sentences(t[...]).first { s in s.split(separator: " ").count >= fewest && !s.hasPrefix("In ") && !names(s) && !publisher(s) }
  }
}

extension Lookup {
  /* its DOI or arXiv id first; else the whole text at Crossref's bibliographic search; else the title it prints at
     Crossref, arXiv and DBLP as byTitle asks them. A record is kept only when the reference agrees with its title:
     holds it whole, or most of its words (a title reworded for publication); a title too short to tell a paper by
     (Same.least) is held whole with the record's first author and year named too */
  public static func reference(_ given: String, added: String) async -> Found? {
    let printed = unbroken(given), text = await Spacing.spaced(printed)
    func agrees(_ f: Found?) -> Found? {
      guard let f else { return nil }
      let title = BibTeX.plain(f.entry["title"] ?? "")
      if Titles.squeezed(title).count < Same.least { return ReferenceIndex.holds(text, title: title, least: Same.leastNamed) && named(f.entry, in: text) ? f : nil }
      return ReferenceIndex.holds(text, title: title) || Same.alike(title, text) && !Titles.squeezed(text).contains(Titles.squeezed(title)) ? f : nil
    }
    if let d = cleanDOI(printed), !isArXivDOI(d), let f = agrees(try? await byDOI(d, added: added, stated: false)) { return f }
    let lower = printed.lowercased()
    if let a = arxivID(in: printed, strict: true) ?? (lower.contains("arxiv") || lower.contains("corr") ? arxivID(in: printed, strict: false) : nil),
       let f = agrees(try? await byArXiv(a, added: added)) { return f }
    if let data = try? await get(address("https://api.crossref.org/works", ["query.bibliographic": searchable(text), "rows": "5", "select": "DOI,title,subtitle", "filter": works])) {
      for hit in crossrefHits(data) where !isArXivDOI(hit.doi) && ReferenceIndex.holds(text, title: hit.title, least: Same.leastNamed) {
        if let f = agrees(try? await byDOI(hit.doi, added: added)) { return f }
      }
    }
    if let title = ReferenceIndex.printedTitle(text) { return agrees(await byTitle(title, added: added)) }
    return await shortTitle(text, added: added)
  }

  /* a reference printing no title of three words or more: its title of two ("Fast r-cnn", "Deep sets") asked of
     Crossref and arXiv, and a record kept only with that title and its first author and year named in the reference */
  static func shortTitle(_ text: String, added: String) async -> Found? {
    guard let title = ReferenceIndex.printedTitle(text, fewest: 2), Titles.squeezed(title).count >= Same.leastNamed else { return nil }
    func kept(_ e: BibEntry) -> Bool { Same.titles(BibTeX.plain(e["title"] ?? ""), title, least: Same.leastNamed) && named(e, in: text) }
    if let data = try? await get(address("https://api.crossref.org/works", ["query.bibliographic": title, "rows": "5", "select": "DOI,title,subtitle", "filter": works])) {
      for hit in crossrefHits(data) where !isArXivDOI(hit.doi) && Same.titles(hit.title, title, least: Same.leastNamed) {
        if let f = try? await byDOI(hit.doi, added: added), kept(f.entry) { return f }
      }
    }
    let phrase = title.replacingOccurrences(of: "[^\\p{L}\\p{N} ]", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    guard let data = try? await get(address("https://export.arxiv.org/api/query", ["search_query": "ti:\"\(phrase)\"", "max_results": "5"])),
          let hit = arxivEntries(data, added: added).first(where: { kept($0.entry) }) else { return nil }
    return try? await byArXiv(hit.entry["eprint"]!, added: added, crossrefAsked: true)
  }

  /// Whether a reference names a record's year and its first author's surname.
  static func named(_ e: BibEntry, in text: String) -> Bool {
    func words(_ s: String) -> [String] {
      s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }
    let here = Set(words(text))
    guard let year = e["year"], here.contains(year), let a = Same.firstAuthor(e) else { return false }
    let surname = words(BibTeX.plain(BibTeX.lastName(a)))
    return !surname.isEmpty && surname.allSatisfy(here.contains)
  }
}
