/* identifiers each in one form whichever way they came, as Zotero's cleanDOI */
import Foundation

extension Lookup {
  static func isArXivDOI(_ doi: String) -> Bool { doi.lowercased().hasPrefix("10.48550/") }

  public enum Input: Equatable {
    case doi(String), arxiv(String), isbn(String), page(URL), bibtex(String), title(String)

    public static func parse(_ text: String) -> [Input] {
      let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
      if t.isEmpty { return [] }
      if t.contains("@") && t.contains("{") && !BibTeX.parse(t).isEmpty { return [.bibtex(t)] }
      return t.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.map(Input.init(line:))
    }

    /* a link is read as a page, not for an id in its address: a bioRxiv address holds its DOI with the version after
       it, and a Zenodo record's ends as an old arXiv id does (records/5624461) */
    public init(line: String) {
      if let a = Lookup.arxivID(in: line, strict: true) { self = .arxiv(a); return }
      if !line.contains(" "), let u = URL(string: line), ["http", "https"].contains(u.scheme?.lowercased() ?? ""), let host = u.host?.lowercased(),
         !["doi.org", "dx.doi.org"].contains(host.hasPrefix("www.") ? String(host.dropFirst(4)) : host) { self = .page(u); return }
      if let d = URL(string: line).flatMap({ $0.host != nil ? Lookup.doi(in: $0) : nil }) ?? Lookup.cleanDOI(line) {
        self = Lookup.isArXivDOI(d) ? Lookup.cleanArXiv(d).map(Input.arxiv) ?? .doi(d) : .doi(d); return
      }
      if let a = Lookup.arxivID(in: line, strict: false), line.count < 40 { self = .arxiv(a); return }
      if let i = Lookup.isbn(in: line) ?? Lookup.cleanISBN(line) { self = .isbn(i); return }
      self = .title(line)
    }
  }

  static let doiPattern = "10\\.[0-9]{4,9}/[^\\s\"<>{}]+"

  static let arxivPattern = "(?:[0-9]{4}\\.[0-9]{4,5}|[a-z\\-]+(?:\\.[A-Z]{2})?/[0-9]{7})"

  /* never running on into the query: Scholar's links to ACM carry ?casa_token=…, which the DOI pattern would take */
  public static func doi(in u: URL) -> String? {
    cleanDOI(u.path) ?? URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.lazy.compactMap { $0.value.flatMap(cleanDOI) }.first
  }

  /* a DOI cut at a line's end ("doi: 10.1073/pnas." and the rest below) gives way to the whole one; the most written is
     taken, as a paper repeats its own in its header and footer and a DOI it cites appears once */
  public static func pageDOI(in text: String) -> String? {
    let t = (text.removingPercentEncoding ?? text).replacingOccurrences(of: "\\", with: "")
    guard let r = try? NSRegularExpression(pattern: doiPattern) else { return nil }
    let all = r.matches(in: t, range: NSRange(t.startIndex..., in: t)).compactMap { Range($0.range, in: t).flatMap { cleanDOI(String(t[$0])) } }
    let whole = all.filter { d in !all.contains { $0.count > d.count && $0.lowercased().hasPrefix(d.lowercased()) } }
    let times = Dictionary(whole.map { ($0.lowercased(), 1) }, uniquingKeysWith: +)
    var best: String?
    for d in whole where best == nil || times[d.lowercased()]! > times[best!.lowercased()]! { best = d }
    return best
  }

  /* strict: only an id that says it is one (arxiv.org/abs/…, arXiv:…) */
  static func arxivID(in s: String, strict: Bool) -> String? {
    let said = "(?i)(?:arxiv\\.org/(?:abs|pdf)/|arxiv:\\s*)(\(arxivPattern))"
    if let r = s.range(of: said, options: .regularExpression) {
      let m = String(s[r]).replacingOccurrences(of: "(?i)^(arxiv\\.org/(abs|pdf)/|arxiv:\\s*)", with: "", options: .regularExpression)
      return m
    }
    if strict { return nil }
    guard let r = s.range(of: "\\b" + arxivPattern + "(?:v[0-9]+)?\\b", options: .regularExpression) else { return nil }
    return String(s[r]).replacingOccurrences(of: "v[0-9]+$", with: "", options: .regularExpression)
  }

  /* DBLP's DOIs carry TeX's backslashes (10.1007/…\_12) */
  public static func cleanDOI(_ s: String) -> String? {
    let t = (s.removingPercentEncoding ?? s).replacingOccurrences(of: "\\", with: "")
    guard let r = t.range(of: doiPattern, options: .regularExpression) else { return nil }
    var d = String(t[r])
    func unopened(_ close: Character, _ open: Character) -> Bool { d.filter { $0 == close }.count > d.filter { $0 == open }.count }
    while let last = d.last, ".,;:".contains(last) || (last == ")" && unopened(")", "(")) || (last == "]" && unopened("]", "[")) {
      d.removeLast()
    }
    return d
  }

  /* arXiv's DOI prefix goes first, as its id follows a full stop ("arXiv.2309.16598") the pattern takes for the middle
     of a number; DBLP's CoRR volume writes the id as abs/… */
  public static func cleanArXiv(_ s: String) -> String? {
    let s = s.replacingOccurrences(of: "(?i)10\\.48550/arxiv\\.", with: "", options: .regularExpression)
    guard let r = s.range(of: "(?<![0-9.])" + arxivPattern + "(?:v[0-9]+)?(?![0-9])", options: .regularExpression) else { return nil }
    return String(s[r]).replacingOccurrences(of: "v[0-9]+$", with: "", options: .regularExpression)
  }

  /* only with a right check digit, so a line of a number alone is an ISBN only if it is one */
  public static func cleanISBN(_ s: String) -> String? {
    let c = Array(s.uppercased().filter { $0.isNumber || $0 == "X" })
    guard c.count == s.filter({ !"- ".contains($0) }).count else { return nil }
    let d = c.map { $0 == "X" ? 10 : Int(String($0)) ?? -1 }
    if d.count == 10, !d.dropLast().contains(10), !d.contains(-1),
       d.enumerated().map({ (10 - $0.offset) * $0.element }).reduce(0, +) % 11 == 0 {
      let twelve = [9, 7, 8] + d.prefix(9)
      return twelve.map(String.init).joined() + String(check13(twelve))
    }
    if d.count == 13, !d.contains(10), !d.contains(-1), [[9, 7, 8], [9, 7, 9]].contains(Array(d.prefix(3))), check13(Array(d.prefix(12))) == d[12] {
      return d.map(String.init).joined()
    }
    return nil
  }

  private static func check13(_ twelve: [Int]) -> Int {
    (10 - twelve.enumerated().map { $0.offset % 2 == 0 ? $0.element : 3 * $0.element }.reduce(0, +) % 10) % 10
  }

  public static func isbn(in s: String) -> String? {
    guard let r = try? NSRegularExpression(pattern: "ISBN(?:-1[03])?:?\\s*((?:97[89][- ]?)?[0-9][0-9- ]{7,14}[0-9Xx])", options: .caseInsensitive) else { return nil }
    for m in r.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
      if let g = Range(m.range(at: 1), in: s), let i = cleanISBN(String(s[g])) { return i }
    }
    return nil
  }
}
