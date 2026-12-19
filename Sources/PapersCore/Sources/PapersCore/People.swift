/* a person is no record of their own: read from the papers' authors each time, nothing kept by hand but a memo. An
   initial for a name or a middle name more or less may be one person or two, so they stay two and are only suggested */
import Foundation

public struct Person: Identifiable, Equatable {
  public var id: String                    /* surname and given names as matched: "nakajima kohei", "valiant leslie g" */
  public var name: String                  /* the fullest spelling */
  public var family: String = ""           /* as matched */
  public var given: [String] = []          /* as matched, an initial a letter: ["leslie", "g"] */
  public var written: String = ""          /* surname first: "Valiant, Leslie G." */
  public var spellings: [String]           /* the fullest first */
  public var papers: [String]              /* newest first */
  public var years: ClosedRange<Int>?
  public var tags: [(name: String, count: Int)]
  public var coauthors: [(id: String, count: Int)]
  public var memo: String?                 /* the memo's file name in papers/people/, if they have one */
  public var starred = false

  public static func == (a: Person, b: Person) -> Bool {
    a.id == b.id && a.name == b.name && a.spellings == b.spellings && a.papers == b.papers && a.years == b.years && a.memo == b.memo
      && a.starred == b.starred
      && a.tags.map(\.name) == b.tags.map(\.name) && a.tags.map(\.count) == b.tags.map(\.count)
      && a.coauthors.map(\.id) == b.coauthors.map(\.id) && a.coauthors.map(\.count) == b.coauthors.map(\.count)
  }
}

public enum People {
  public static let folder = "people"

  public struct Name {
    public let shown: String, written: String
    public let family: String, given: [String]
    public var id: String { ([family] + given).joined(separator: " ") }
  }
  public static func parse(_ raw: String) -> Name? {
    let n = raw.trimmingCharacters(in: .whitespaces)
    guard !n.isEmpty, n.lowercased() != "others" else { return nil }
    if n.hasPrefix("{") && n.hasSuffix("}") {   /* one piece: an institution */
      let whole = BibTeX.plain(n)
      return Name(shown: whole, written: n, family: Search.fold(whole), given: [])
    }
    let last = BibTeX.lastName(n)
    let first: String
    if let comma = n.firstIndex(of: ",") { first = BibTeX.plain(String(n[n.index(after: comma)...])).trimmingCharacters(in: .whitespaces) }
    else { first = String(BibTeX.plain(n).dropLast(last.count)).trimmingCharacters(in: .whitespaces) }
    return Name(shown: first.isEmpty ? last : "\(first) \(last)", written: first.isEmpty ? last : "\(last), \(first)",
                family: Search.fold(last), given: givenNames(first))
  }

  /* two or three capitals with no period are initials, as Scholar writes them ("FM") */
  public static func givenNames(_ s: String) -> [String] {
    let spaced = s.replacingOccurrences(of: ".", with: " ").replacingOccurrences(of: #"\s*-\s*"#, with: "-", options: .regularExpression)
    return spaced.split(whereSeparator: \.isWhitespace).flatMap { w -> [String] in
      let t = String(w)
      return (2...3).contains(t.count) && t.allSatisfy(\.isUppercase) ? t.map { Search.fold(String($0)) } : [Search.fold(t)]
    }
  }

  /* suggested, never joined */
  public static func mayBeOne(_ a: [String], _ b: [String]) -> Bool {
    guard a != b, !a.isEmpty, !b.isEmpty else { return false }
    return zip(a, b).allSatisfy(agree)
  }
  private static func agree(_ x: String, _ y: String) -> Bool {
    if x == y { return true }
    let xs = x.split(separator: "-"), ys = y.split(separator: "-")
    if xs.count > 1, xs.count == ys.count { return zip(xs, ys).allSatisfy { agree(String($0), String($1)) } }
    if x.count == 1 { return y.hasPrefix(x) }
    if y.count == 1 { return x.hasPrefix(y) }
    return false
  }

  public static func mayBeOne(with p: Person, among people: [Person]) -> [Person] {
    people.filter { $0.family == p.family && mayBeOne($0.given, p.given) }
  }

  public static func initialsOnly(_ n: Name) -> Bool { initialsOnly(n.given) }
  public static func initialsOnly(_ given: [String]) -> Bool { !given.isEmpty && given.allSatisfy { $0.split(separator: "-").allSatisfy { $0.count == 1 } } }

  /* a name is only filled in, never put in place of another */
  public static func completed(_ authors: String, from other: String) -> String {
    let theirs = BibTeX.names(other).compactMap(parse)
    return BibTeX.names(authors).map { raw in
      guard let n = parse(raw), initialsOnly(n) else { return raw.trimmingCharacters(in: .whitespaces) }
      let fits = theirs.filter { $0.family == n.family && !initialsOnly($0) && mayBeOne($0.given, n.given) }
      return fits.count == 1 ? fits[0].written : raw.trimmingCharacters(in: .whitespaces)
    }.joined(separator: " and ")
  }

  public static func renamed(_ authors: String, _ id: String, to written: String) -> String {
    BibTeX.names(authors).map { parse($0)?.id == id ? written : $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " and ")
  }

  /* a publisher may write "Ustun" for "Üstün" */
  public static func fuller(_ a: String, _ b: String) -> Bool {
    let la = a.filter(\.isLetter).count, lb = b.filter(\.isLetter).count
    if la != lb { return la > lb }
    let accents = { (s: String) in s.unicodeScalars.filter { $0.value > 127 }.count }
    let aa = accents(a), ab = accents(b)
    return aa != ab ? aa > ab : a < b
  }

  private typealias Gathered = (spellings: [String: Name], keys: [String], years: [Int], tags: [String: Int], co: [String: Int])

  /* the papers newest first, as a person's papers are listed; `only`, the people to gather, else everyone */
  private static func gather(_ papers: [Paper], only: Set<String>? = nil, progress: ((Int, Int) -> Void)? = nil) -> [String: Gathered] {
    var byID: [String: Gathered] = [:]
    for (n, p) in papers.sorted(by: { ($0.year, $0.key) > ($1.year, $1.key) }).enumerated() {
      if let progress, n % 500 == 0 { progress(n, papers.count) }
      let authors = p.entry.names.compactMap(parse)
      let ids = Set(authors.map(\.id))
      for a in authors where only.map({ $0.contains(a.id) }) ?? true {
        var r = byID[a.id] ?? ([:], [], [], [:], [:])
        r.spellings[a.shown] = a
        if !r.keys.contains(p.key) {
          r.keys.append(p.key)
          if let y = Int(p.year) { r.years.append(y) }
          for t in Set(p.tags.map { String($0.split(separator: "/").first ?? "") }) where !t.isEmpty { r.tags[t, default: 0] += 1 }
          for other in ids where other != a.id { r.co[other, default: 0] += 1 }
        }
        byID[a.id] = r
      }
    }
    return byID
  }
  /// The people whose memo is not the same file in `a` and `b`.
  public static func memoChanged(_ a: [String], _ b: [String]) -> Set<String> {
    let x = memoFiles(a), y = memoFiles(b)
    return Set(x.keys).union(y.keys).filter { x[$0] != y[$0] }
  }
  private static func memoFiles(_ memos: [String]) -> [String: String] {
    var memoOf: [String: String] = [:]
    for file in memos where file.lowercased().hasSuffix(".md") {
      if let id = parse(String(file.dropLast(3)))?.id { memoOf[id] = file }
    }
    return memoOf
  }
  private static func person(_ id: String, _ r: Gathered, memo: String?, starred: Bool) -> Person {
    let spellings = r.spellings.keys.sorted(by: fuller), fullest = spellings.first.flatMap { r.spellings[$0] }
    return Person(id: id, name: spellings.first ?? id, family: fullest?.family ?? "", given: fullest?.given ?? [],
                  written: fullest?.written ?? "", spellings: spellings, papers: r.keys,
                  years: r.years.isEmpty ? nil : r.years.min()!...r.years.max()!,
                  tags: r.tags.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { ($0.key, $0.value) },
                  coauthors: r.co.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { ($0.key, $0.value) },
                  memo: memo, starred: starred)
  }
  /* the people's order: by surname, then name, then id */
  private static func order(_ p: Person) -> (String, String, String) { (Search.fold(surname(p.name)), p.name, p.id) }
  private static func before(_ a: (String, String, String), _ b: (String, String, String)) -> Bool { a < b }

  /// `progress`: the papers gone through and how many, told every five hundred.
  public static func index(_ papers: [Paper], memos: [String] = [], starred: Set<String> = [], progress: ((Int, Int) -> Void)? = nil) -> [Person] {
    let memoOf = memoFiles(memos)
    return gather(papers, progress: progress).map { id, r in person(id, r, memo: memoOf[id], starred: starred.contains(id)) }
      .map { (order($0), $0) }
      .sorted { before($0.0, $1.0) }
      .map(\.1)
  }

  /// The people as `index` would make them after the papers `changed` became what `paper` gives (nil, gone), `was` what
  /// they were: only the people those papers name, before or after, made again from their own papers. `also`: people to
  /// make again though no paper of theirs changed (their star, their memo).
  public static func updated(_ people: [Person], byID: [String: Person], changed: Set<String>, was: [String: Paper],
                             paper: (String) -> Paper?, memos: [String], starred: Set<String>, also: Set<String> = []) -> (people: [Person], made: [Person], gone: Set<String>) {
    func ids(_ p: Paper?) -> Set<String> { Set((p?.entry.names ?? []).compactMap(parse).map(\.id)) }
    let now = Dictionary(uniqueKeysWithValues: changed.map { ($0, paper($0)) })
    var touched = also
    for k in changed { touched.formUnion(ids(was[k])); touched.formUnion(ids(now[k] ?? nil)) }
    guard !touched.isEmpty else { return (people, [], []) }
    var keys = Set<String>()
    for id in touched { keys.formUnion(byID[id]?.papers ?? []) }
    keys.subtract(changed)
    let theirs = keys.compactMap(paper) + changed.compactMap { now[$0] ?? nil }
    let memoOf = memoFiles(memos)
    let made = gather(theirs, only: touched).map { id, r in person(id, r, memo: memoOf[id], starred: starred.contains(id)) }
    let gone = touched.subtracting(made.map(\.id))
    var list = people.filter { !touched.contains($0.id) }
    for p in made {
      let o = order(p)
      var lo = 0, hi = list.count
      while lo < hi { let mid = (lo + hi) / 2; if before(order(list[mid]), o) { lo = mid + 1 } else { hi = mid } }
      list.insert(p, at: lo)
    }
    return (list, made, gone)
  }

  /* "von Kügelgen" sorts by K */
  public static func surname(_ shown: String) -> String { String(shown.split(separator: " ").last ?? Substring(shown)) }
}

extension Library {
  public var peopleRoot: URL { root.appendingPathComponent(People.folder) }

  public var memos: [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: peopleRoot.path)) ?? []).filter { !$0.hasPrefix(".") && $0.lowercased().hasSuffix(".md") && !$0.contains(".other-version-") }   /* a version kept aside is no memo */
  }

  public func memoURL(_ p: Person) -> URL {
    peopleRoot.appendingPathComponent(p.memo ?? (p.name.replacingOccurrences(of: "/", with: "-") + ".md"))
  }

  public func setMemo(_ text: String, of p: Person) throws {
    let url = memoURL(p)
    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
      return
    }
    try FileManager.default.createDirectory(at: peopleRoot, withIntermediateDirectories: true)
    try Data(text.utf8).write(to: url, options: .atomic)
  }
}
