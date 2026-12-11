/* a venue's short name, for showing; the entry keeps the name as published, which a reference list may need. A journal
   with no acronym is shown in full, never by its ISO 4 abbreviation, which is for print and hard to read */
import Foundation

public enum Venues {
  /* a name inside another's comes after it (AIES before AAAI, PAKDD before KDD, the SIAM data mining conference before
     the IEEE one); a venue's words are its whole name up to a comma or a colon, as a longer name that begins with them
     is another venue (International Conference on Machine Learning and Applications is not ICML) */
  public static let known: [(short: String, words: [String])] = [
    /* conferences */
    ("AIES", ["conference on ai ethics and society"]),
    ("AAMAS", ["autonomous agents and multiagent systems", "autonomous agents and multi agent systems"]),
    ("AAAI", ["aaai conference on artificial intelligence", "national conference on artificial intelligence"]),
    ("IJCAI", ["international joint conference on artificial intelligence"]),
    ("ECAI", ["european conference on artificial intelligence"]),
    ("NeurIPS", ["neural information processing systems"]),
    ("ICML", ["international conference on machine learning"]),
    ("ICLR", ["international conference on learning representations"]),
    ("COLM", ["conference on language modeling"]),
    ("MLSys", ["conference on machine learning and systems", "proceedings of machine learning and systems"]),
    ("ACML", ["asian conference on machine learning"]),
    ("CoRL", ["conference on robot learning"]),
    ("FAccT", ["conference on fairness accountability and transparency"]),
    ("AISTATS", ["artificial intelligence and statistics"]),
    ("UAI", ["uncertainty in artificial intelligence"]),
    ("COLT", ["conference on learning theory"]),
    ("CLeaR", ["conference on causal learning and reasoning"]),
    ("PAKDD", ["pacific asia conference on knowledge discovery and data mining"]),
    ("ECML PKDD", ["european conference on machine learning", "principles and practice of knowledge discovery in databases",
                   "machine learning and knowledge discovery in databases"]),
    ("KDD", ["knowledge discovery and data mining", "knowledge discovery in data mining"]),
    ("SDM", ["siam international conference on data mining"]),
    ("ICDM", ["international conference on data mining"]),
    ("ICDE", ["international conference on data engineering"]),
    ("SIGMOD", ["international conference on management of data"]),
    ("VLDB", ["vldb endowment", "vldb endow", "very large data bases"]),
    ("WSDM", ["web search and data mining"]),
    ("CIKM", ["information and knowledge management"]),
    ("SIGIR", ["research and development in information retrieval"]),
    ("RecSys", ["conference on recommender systems"]),
    ("WWW", ["web conference", "world wide web conference"]),
    ("CVPR", ["computer vision and pattern recognition"]),
    ("ICCV", ["international conference on computer vision"]),
    ("ECCV", ["european conference on computer vision", "computer vision eccv"]),
    ("WACV", ["winter conference on applications of computer vision"]),
    ("BMVC", ["british machine vision conference"]),
    ("NAACL", ["north american chapter of the association for computational linguistics"]),
    ("EMNLP", ["empirical methods in natural language processing"]),
    ("EACL", ["european chapter of the association for computational linguistics"]),
    ("ACL", ["annual meeting of the association for computational linguistics"]),
    ("COLING", ["international conference on computational linguistics"]),
    ("ICASSP", ["international conference on acoustics speech and signal processing"]),
    ("CHI", ["conference on human factors in computing systems"]),
    ("EC", ["acm conference on economics and computation"]),
    /* journals */
    ("JMLR", ["journal of machine learning research"]),
    ("TMLR", ["transactions on machine learning research"]),
    ("TACL", ["transactions of the association for computational linguistics"]),
    ("JAIR", ["journal of artificial intelligence research"]),
    ("TPAMI", ["transactions on pattern analysis and machine intelligence"]),
    ("TNNLS", ["transactions on neural networks and learning systems"]),
    ("TKDE", ["transactions on knowledge and data engineering"]),
    ("PNAS", ["national academy of sciences", "national academy of sciences of the united states of america"]),
    ("JASA", ["journal of the american statistical association"]),
  ]
  /* names also inside other names: matched whole only */
  public static let whole: [String: String] = ["artificial intelligence": "AIJ"]

  /* nil to show it in full; FAccT was FAT* before 2021 */
  public static func short(_ name: String, year: String = "", own: [String: String] = [:]) -> String? {
    let plain = name.trimmingCharacters(in: .whitespacesAndNewlines)
    if let s = own[plain] { return s.isEmpty ? nil : s }
    let memo = plain + "\u{1}" + year
    if let s = lock.withLock({ found[memo] }) { return s }
    let s = known(plain, year)
    lock.withLock { if found.count > 50_000 { found = [:] }; found[memo] = .some(s) }
    return s
  }
  /* the catalogue asks it of every paper each time the library is read: matching every time took a third of a star's
     time at 20,000 papers */
  nonisolated(unsafe) private static var found: [String: String?] = [:]
  private static let lock = NSLock()
  private static func known(_ plain: String, _ year: String) -> String? {
    let n = normal(plain)
    /* a workshop is not its conference, nor a companion volume or extended abstracts its main proceedings */
    guard !n.isEmpty, !["workshop", "companion", "extended abstracts"].contains(where: n.contains) else { return nil }
    if let s = whole[n] { return s }
    let p = parts(plain)
    for (short, words) in known {
      if n == short.lowercased() || words.contains(where: { names(p, $0.split(separator: " ").map(String.init), short) }) {
        if short == "FAccT", let y = Int(year), y < 2021 { return "FAT*" }
        return short
      }
    }
    return nil
  }

  /* NeurIPS writes "Advances in Neural Information Processing Systems" as its journal */
  public static func proceedings(_ name: String) -> Bool {
    let n = name.lowercased()
    return ["proceedings", "conference", "workshop", "symposium", "neural information processing systems"].contains { n.contains($0) }
  }

  /* ---------- the venue a paper's first page says it was published at ---------- */

  public struct Venue: Equatable {
    public var name: String; public var journal = false; public var year: String; public var volume: String?
    public var publisher: String?
    public init(name: String, journal: Bool = false, year: String, volume: String? = nil, publisher: String? = nil) {
      self.name = name; self.journal = journal; self.year = year; self.volume = volume; self.publisher = publisher
    }
  }

  public static let full: [String: (name: String, journal: Bool)] = [
    "ICLR": ("International Conference on Learning Representations", false), "COLM": ("Conference on Language Modeling", false),
    "TMLR": ("Transactions on Machine Learning Research", true), "NeurIPS": ("Advances in Neural Information Processing Systems", false),
  ]

  /* the line a venue's style prints on a published paper's first page: "Published as a conference paper at ICLR 2019"
     (ICLR's, COLM's); "Published in Transactions on Machine Learning Research (02/2024)" (TMLR's); "Proceedings of the
     38th International Conference on Machine Learning, PMLR 139, 2021. Copyright 2021 by the author(s)." (every PMLR
     volume's footer); "35th Conference on Neural Information Processing Systems (NeurIPS 2021)" (NeurIPS's) */
  public static func line(_ page: String) -> Venue? {
    let t = page.replacingOccurrences(of: "(?<=[a-z])-[ \\t]*\\n\\s*(?=[a-z])", with: "", options: .regularExpression)
      .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
      .replacingOccurrences(of: "(\\d+) (st|nd|rd|th)\\b", with: "$1$2", options: .regularExpression)   /* "38 th", a superscript read apart */
    func match(_ pattern: String) -> [String]? {
      guard let r = try? NSRegularExpression(pattern: pattern), let m = r.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) else { return nil }
      let whole = Range(m.range, in: t).map { String(t[$0]) } ?? ""
      let after = Range(m.range, in: t).map { String(t[$0.upperBound...].prefix(40)) } ?? ""
      if (whole + after).lowercased().contains("workshop") { return nil }
      return (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: t).map { String(t[$0]) } ?? "" }
    }
    if let g = match("Published as a conference paper at ([A-Z][A-Za-z]+) ((?:19|20)\\d{2})\\b") {
      let known = full[g[0]]
      return Venue(name: known?.name ?? g[0], journal: known?.journal ?? false, year: g[1])
    }
    if let g = match("Published in ([A-Z][A-Za-z ,&:-]{5,100}?) \\((?:\\d{1,2}/)?((?:19|20)\\d{2})\\)") {
      return Venue(name: g[0], journal: true, year: g[1])
    }
    if let g = match("Proceedings of the (\\d+(?:st|nd|rd|th) [A-Z][A-Za-z ,&:-]+?)(?: \\([A-Z]+\\))?(?:,| (?:19|20)\\d{2}).{0,80}?PMLR:? (?:Volume |volume )?(\\d+)[^0-9]{0,40}?(?:((?:19|20)\\d{2})|Copyright ((?:19|20)\\d{2}))") {
      let name = "Proceedings of the " + g[0].trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
      let year = !g[2].isEmpty ? g[2] : !g[3].isEmpty ? g[3] : (t.range(of: "Copyright ((19|20)\\d{2})", options: .regularExpression).map { String(t[$0].suffix(4)) } ?? "")
      return year.isEmpty ? nil : Venue(name: name, year: year, volume: g[1], publisher: "PMLR")
    }
    if let g = match("\\d+(?:st|nd|rd|th) Conference on Neural Information Processing Systems \\((?:NeurIPS|NIPS) ((?:19|20)\\d{2})\\)") {
      return Venue(name: full["NeurIPS"]!.name, year: g[0])
    }
    return nil
  }

  public static func names(_ p: [(word: String, ends: Bool)], _ words: [String], _ short: String) -> Bool {
    guard !words.isEmpty, p.count >= words.count else { return false }
    let tail = Set(short.lowercased().split(separator: " ").map(String.init) + ["pmlr"])
    for i in 0...(p.count - words.count) where (0..<words.count).allSatisfy({ p[i + $0].word == words[$0] }) {
      var j = i + words.count - 1
      while !p[j].ends, j + 1 < p.count, tail.contains(p[j + 1].word) { j += 1 }
      if p[j].ends { return true }
    }
    return false
  }

  /* a dash between words ends a part, as in "Computer Vision - ECCV 2020 - 16th European Conference" */
  public static func parts(_ name: String) -> [(word: String, ends: Bool)] {
    var out: [(word: String, ends: Bool)] = [], word = ""
    func put(_ ends: Bool) {
      if !word.isEmpty, !dropped(word) { out.append((word, false)) }
      word = ""
      if ends, !out.isEmpty { out[out.count - 1].ends = true }
    }
    let s = name.lowercased().replacingOccurrences(of: "&", with: " and ").replacingOccurrences(of: " - ", with: " \u{2013} ")
    for c in s {
      if c.isLetter || c.isNumber { word.append(c) } else { put(",:;()[]\u{2013}\u{2014}".contains(c)) }
    }
    put(true)
    return out
  }

  private static let ordinals: Set<String> = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth",
                                              "eleventh", "twelfth", "thirteenth", "fourteenth", "fifteenth", "sixteenth", "seventeenth",
                                              "eighteenth", "nineteenth", "twentieth", "thirtieth", "fortieth", "fiftieth",
                                              "twenty", "thirty", "forty", "fifty", "sixty"]
  private static func dropped(_ w: String) -> Bool {
    ordinals.contains(w) || w.allSatisfy(\.isNumber)
      || (w.count > 2 && w.dropLast(2).allSatisfy(\.isNumber) && ["st", "nd", "rd", "th"].contains(String(w.suffix(2))))
  }

  public static func normal(_ name: String) -> String {
    var s = name.lowercased().replacingOccurrences(of: "&", with: " and ")
    s = String(s.map { $0.isLetter || $0.isNumber ? $0 : " " })
    var words = s.split(separator: " ").map(String.init)
    words.removeAll(where: dropped)
    var out = words.joined(separator: " ")
    for lead in ["proceedings of the ", "proceedings of ", "proceedings "] where out.hasPrefix(lead) { out.removeFirst(lead.count); break }
    return out
  }
}
