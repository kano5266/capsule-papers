import Foundation
import UniformTypeIdentifiers
import CommonRules

/* a tag not pinned is not a list but a filter over whichever list is open */
public enum Place: Hashable, RawRepresentable {
  case all, recent, starred, noPDF, retracted, untagged, people, strays, trash
  case tag(String)

  /* spelt out, not looked up: a RawRepresentable's == compares raw values, so a rawValue that compared places would
     call itself */
  private static let fixed: [String: Place] = ["all": .all, "recent": .recent, "starred": .starred, "noPDF": .noPDF, "retracted": .retracted,
                                               "untagged": .untagged, "people": .people, "strays": .strays, "trash": .trash]
  public init?(rawValue: String) {
    if rawValue.hasPrefix("tag:") { self = .tag(String(rawValue.dropFirst(4))) } else if let p = Self.fixed[rawValue] { self = p } else { return nil }
  }
  public var rawValue: String {
    switch self {
    case .all: "all"
    case .recent: "recent"
    case .starred: "starred"
    case .noPDF: "noPDF"
    case .retracted: "retracted"
    case .untagged: "untagged"
    case .people: "people"
    case .strays: "strays"
    case .trash: "trash"
    case .tag(let t): "tag:" + t
    }
  }

  public var title: String {
    switch self {
    case .all: String(localized: "All Papers")
    case .recent: String(localized: "Recently Added")
    case .starred: String(localized: "Starred")
    case .noPDF: String(localized: "No PDF")
    case .retracted: String(localized: "Retracted")
    case .untagged: String(localized: "Untagged")
    case .people: String(localized: "People")
    case .strays: String(localized: "Not Papers")
    case .trash: String(localized: "Trash")
    case .tag(let t): String(t.split(separator: "/").last ?? "")
    }
  }
  /* the Trash and Not Papers show other things, and hold every paper for the count's sake */
  public func holds(_ p: Paper) -> Bool {
    switch self {
    case .all, .people, .strays, .trash: true
    case .recent: Day.since(p.added) <= 30
    case .starred: p.starred
    case .noPDF: !p.hasPaperPDF
    case .retracted: p.entry["retraction"] != nil   /* as Crossref records it */
    case .untagged: p.tags.isEmpty
    case .tag(let t): p.carries(t)
    }
  }
  public var tag: String? { if case .tag(let t) = self { t } else { nil } }
}

/* the retraction field as the weekly check writes it, the notice's DOI and its day ("<DOI>, yyyy-MM-dd"), either
   missing */
public struct Retraction: Equatable {
  public let notice: String?, day: String?
  public init?(_ p: Paper) {
    guard let v = p.entry["retraction"] else { return nil }
    let parts = v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    notice = parts.first { $0.hasPrefix("10.") }
    day = parts.first { $0.count == 10 && $0.first?.isNumber == true }
  }
}

public enum Day {
  private static let entry: DateFormatter = {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f
  }()
  /* English as en_GB: 21 Oct */
  private static func shown(_ template: String) -> DateFormatter {
    let language = Bundle.main.preferredLocalizations.first ?? "en"
    let f = DateFormatter(); f.locale = Locale(identifier: language == "en" ? "en_GB" : language); f.setLocalizedDateFormatFromTemplate(template); return f
  }
  private static let thisYear = shown("d MMM"), earlier = shown("MMM yyyy"), whole = shown("d MMM yyyy")
  /* an added field is a moment (yyyy-MM-ddTHH:mm:ssZ) or, in older entries, a day (yyyy-MM-dd) */
  private static let moment = ISO8601DateFormatter()
  private static func date(_ s: String) -> Date? {
    if let d = lock.withLock({ read[s] }) { return d }
    let d = s.count > 10 ? moment.date(from: s) : entry.date(from: s)
    lock.withLock { read[s] = d }
    return d
  }
  /* Recently Added's count reads every paper's day at every redraw */
  nonisolated(unsafe) private static var read: [String: Date?] = [:]
  private static let lock = NSLock()

  /* infinite for no day */
  public static func since(_ day: String) -> Double {
    date(day).map { Date().timeIntervalSince($0) / 86400 } ?? .infinity
  }
  public static func short(_ day: String) -> String {
    guard let d = date(day) else { return day }
    if Calendar.current.isDateInToday(d) { return String(localized: "Today") }
    return (Calendar.current.isDate(d, equalTo: Date(), toGranularity: .year) ? thisYear : earlier).string(from: d)
  }
  public static func long(_ day: String) -> String { date(day).map(whole.string) ?? day }
  private static let time = shown("HH:mm")
  public static func moment(_ d: Date) -> String {
    if Calendar.current.isDateInToday(d) { return String(localized: "Today, \(time.string(from: d))") }
    if Calendar.current.isDate(d, equalTo: Date(), toGranularity: .year) { return String(localized: "\(thisYear.string(from: d)), \(time.string(from: d))", comment: "a day and a time") }
    return whole.string(from: d)
  }
}

/* what the columns show and sort by is worked out the first time each is read, and kept: worked out at every redraw and
   every comparison of a sort, it was most of a list switch's time in a large library; worked out for every row as the
   rows were made, it was 1.2 s of a launch at 20,000 papers, for the thirty rows the table draws and the one column it
   sorts by. A row is read on one thread at a time (made and sorted at launch, then the main thread's) */
/* a reference: a list, a sort and the table pass rows around, and a struct of fifteen strings copied at each was a
   third of a star's time at 20,000 papers */
public final class Row: Identifiable, @unchecked Sendable {
  public let id: String
  public let paper: Paper
  public let file: String?
  private let givenChildren: [Row]?, fileDays: ((String) -> String)?
  /* a paper's file rows, made the first time they are asked for: the table asks for an opened paper's only */
  public private(set) lazy var children: [Row]? = givenChildren ?? fileDays.flatMap { day in
    paper.files.isEmpty ? nil : paper.files.map { f in Row(id: "\(paper.key)/\(f)", paper: paper, file: f, children: nil, fileDay: day(f)) }
  }
  let fileDay: String     /* a file's: the day it came into the folder */
  private let venues: [String: String]?, givenVenue: String
  private var own: Bool { file == nil }
  public private(set) lazy var venueName: String = venues.map { paper.venueShown(own: $0) } ?? givenVenue
  public private(set) lazy var title: String = file ?? paper.title
  public private(set) lazy var authors: String = {
    guard let file else { return paper.shortAuthors }
    return [Row.role(file, paper.key), paper.marked.contains(file) ? String(localized: "marked up", comment: "a PDF that differs from its original") : ""].filter { !$0.isEmpty }.joined(separator: " · ")
  }()
  public private(set) lazy var year: String = own ? paper.year : ""
  public private(set) lazy var venue: String = own ? venueName : ""
  public private(set) lazy var added: String = own ? paper.added : fileDay
  public private(set) lazy var tagNames: String = own ? paper.tags.joined(separator: ", ") : ""
  public private(set) lazy var key: String = own ? paper.key : ""
  public private(set) lazy var type: String = own ? paper.entry.type : ""
  public private(set) lazy var ident: String = own ? (paper.entry["doi"] ?? paper.arXiv.map { "arXiv:\($0)" } ?? "") : ""
  public private(set) lazy var fileCount: Int = own ? paper.files.count : 0
  public private(set) lazy var starredSort: Int = own && paper.starred ? 1 : 0
  public private(set) lazy var readingSort: Int = own ? [nil, .read, .toRead].firstIndex(of: paper.reading) ?? 0 : 0   /* To Read last, so first when descending */

  public init(id: String, paper: Paper, file: String?, children: [Row]?, venueName: String = "", fileDay: String = "") {
    self.id = id; self.paper = paper; self.file = file; givenChildren = children; fileDays = nil; self.fileDay = fileDay
    venues = nil; givenVenue = venueName
  }
  /// A paper's row: the venue's name worked out from `venues` when first read, its file rows when first asked for, each
  /// file's day from `fileDays`.
  public init(paper: Paper, venues: [String: String], fileDays: @escaping (String) -> String) {
    id = paper.key; self.paper = paper; file = nil; givenChildren = nil; self.fileDays = fileDays; fileDay = ""
    self.venues = venues; givenVenue = ""
  }

  /* "key" for a paper, "key/file" for one of its files */
  public static func parts(_ id: ID) -> (key: String, file: String?) {
    guard let slash = id.firstIndex(of: "/") else { return (id, nil) }
    return (String(id[..<slash]), String(id[id.index(after: slash)...]))
  }

  public static func role(_ file: String, _ key: String) -> String {
    if file == Documents.note(key) { return String(localized: "note", comment: "a paper's file: its note, lowercase as a file row's kind") }
    guard let r = Documents.role(of: file, key: key) else { return "" }
    return r.label.lowercased()
  }
  public static func symbol(_ file: String, folder: Bool = false) -> String {
    if folder { return "folder" }
    if file.hasSuffix(".md") { return "note.text" }
    let text = UTType(filenameExtension: Documents.ext(file))?.conforms(to: .text) == true
    return text ? "doc.plaintext" : "doc"
  }
}


/* what the window shows of a library, made once each time the folder is read */
public final class Catalog {
  public private(set) var rows: [String: Row] = [:]
  public private(set) var byKey: [String: Paper] = [:]
  public private(set) var listCounts: [Place: Int] = [:]
  public private(set) var tagCounts: [String: Int] = [:]
  public private(set) var tagsKnown: [String] = []
  private var papers: [Paper] = []
  private var venues: [String: String] = [:]   /* the ones the rows were made with */
  /* a list's rows are these filtered, so switching lists sorts nothing, as Zotero's */
  private var sorted: (order: [KeyPathComparator<Row>], rows: [Row])?
  /* the same order by number, kept beside it: worked out from the rows at each list, it hashed every key at every star */
  private var sortedNumbers: [Int32]?

  public init() {}
  /* `reusing`: a paper the same as there keeps its row */
  /* `concurrent` needs a fileDay safe on any thread */
  public init(_ papers: [Paper], info: LibraryInfo, reusing old: Catalog? = nil, concurrent: Bool = false, fileDay: @escaping (String, String) -> String) {
    self.papers = papers
    if let old { numberOf = old.numberOf; keyOf = old.keyOf; filesOf = old.filesOf }
    for p in papers { numbered(p) }
    byKey = Dictionary(papers.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
    let venues = info.venues ?? [:]
    let same = old.map { $0.venues == venues } ?? false
    self.venues = venues
    func row(_ p: Paper) -> Row {
      if same, let r = old?.rows[p.key], r.paper == p { return r }
      return Self.row(p, venues: venues, fileDay: fileDay)
    }
    if concurrent, papers.count > 500 {
      let made = withoutActuallyEscaping(row) { row -> [Row] in
        let chunk = 256, chunks = (papers.count + chunk - 1) / chunk
        var parts = [[Row]](repeating: [], count: chunks)
        parts.withUnsafeMutableBufferPointer { out in
          let base = out.baseAddress!
          DispatchQueue.concurrentPerform(iterations: chunks) { c in
            base[c] = papers[(c * chunk)..<min(papers.count, (c + 1) * chunk)].map(row)
          }
        }
        return parts.flatMap { $0 }
      }
      rows = Dictionary(made.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    } else {
      rows = Dictionary(papers.map { ($0.key, row($0)) }, uniquingKeysWith: { a, _ in a })
    }
    var counts: [String: Int] = [:]
    for p in papers { for t in Self.tags(p) { counts[t, default: 0] += 1 } }
    tagCounts = counts
    listCounts = Dictionary(uniqueKeysWithValues: Self.lists.map { l in (l, papers.filter(l.holds).count) })
    tagsKnown = Set(info.tags.keys).union(tagCounts.keys).sorted(by: TagName.order)
  }

  /// The papers in `changed` (LibraryChange.keys) taken out and put back, as Zotero sorts only what changed; every
  /// other row, count and place in the order kept as it is. False, and nothing done, when the venues' names moved or
  /// more than a tenth of the papers changed: then a catalog is made afresh.
  public func update(_ papers: [Paper], info: LibraryInfo, changed: Set<String>, paper: (String) -> Paper?, fileDay: @escaping (String, String) -> String) -> Bool {
    guard venues == (info.venues ?? [:]), changed.count <= max(8, papers.count / 10) else { return false }
    var gone: [Row] = [], made: [Row] = []
    for k in changed {
      if let p = byKey[k] {
        for t in Self.tags(p) { tagCounts[t, default: 0] -= 1; if tagCounts[t] == 0 { tagCounts[t] = nil } }
        for l in Self.lists where l.holds(p) { listCounts[l, default: 0] -= 1 }
      }
      if let r = rows[k] { gone.append(r) }
      if let p = paper(k) {
        let r = Self.row(p, venues: venues, fileDay: fileDay)
        byKey[k] = p; rows[k] = r; made.append(r); numbered(p)
        for t in Self.tags(p) { tagCounts[t, default: 0] += 1 }
        for l in Self.lists where l.holds(p) { listCounts[l, default: 0] += 1 }
      } else { byKey[k] = nil; rows[k] = nil }
    }
    self.papers = papers
    if var s = sorted {
      /* each found where the order puts it, the rows being as they were: ties fall by key, so the place is exact; the
         order by number moved the same */
      var numbers = sortedNumbers
      for r in gone {
        var i = Self.place(r, in: s.rows, by: s.order)
        if !(i < s.rows.count && s.rows[i] === r) { i = s.rows.firstIndex { $0 === r } ?? -1 }
        if i >= 0 { s.rows.remove(at: i); numbers?.remove(at: i) }
      }
      for r in made.sorted(by: { $0.id < $1.id }) {
        let i = Self.place(r, in: s.rows, by: s.order)
        s.rows.insert(r, at: i)
        if let n = numberOf[r.id] { numbers?.insert(n, at: i) } else { numbers = nil }
      }
      sorted = s; sortedNumbers = numbers
    }
    tagsKnown = Set(info.tags.keys).union(tagCounts.keys).sorted(by: TagName.order)
    return true
  }

  private static let lists: [Place] = [.all, .recent, .starred, .noPDF, .retracted, .untagged]
  private static func tags(_ p: Paper) -> Set<String> { Set(p.tags.flatMap(TagName.paths)) }
  private static func row(_ p: Paper, venues: [String: String], fileDay: @escaping (String, String) -> String) -> Row {
    Row(paper: p, venues: venues, fileDays: { f in fileDay(p.key, f) })
  }

  /* ---------- by number: what a table asks as it draws ---------- */

  /* each paper's number, given the first time it is seen and kept while the app runs, carried from catalog to catalog:
     a paper's place in the library's array moves as papers come and go */
  private var numberOf: [String: Int32] = [:]
  private var keyOf: [String] = []
  private var filesOf: [Bool] = []   /* whether it has files, by number: whether its row opens */
  private func numbered(_ p: Paper) {
    if let n = numberOf[p.key] { filesOf[Int(n)] = !p.files.isEmpty; return }
    numberOf[p.key] = Int32(keyOf.count); keyOf.append(p.key); filesOf.append(!p.files.isEmpty)
  }
  public func number(of key: String) -> Int32? { numberOf[key] }
  public func key(_ n: Int32) -> String { keyOf[Int(n)] }
  /// Whether the paper has files, so its row opens.
  public func opens(_ n: Int32) -> Bool { filesOf[Int(n)] }
  /// The paper's row, made when its strings are first read; nil for a paper gone.
  public func row(_ n: Int32) -> Row? { rows[keyOf[Int(n)]] }
  public func files(_ n: Int32) -> [String] { byKey[keyOf[Int(n)]]?.files ?? [] }
  /// `shown` in `order`, by number.
  public func list(of shown: [Paper], sortedBy order: [KeyPathComparator<Row>]) -> [Int32] {
    let all = rows(sortedBy: order), numbers = sortedNumbers(all)
    if shown.count == all.count { return numbers }
    let holds = Set(shown.map(\.key))
    return zip(all, numbers).compactMap { holds.contains($0.0.id) ? $0.1 : nil }
  }
  /// The papers that pass `test`, in `order`, by number: one pass over the sorted rows, no key looked up.
  public func list(sortedBy order: [KeyPathComparator<Row>], where test: (Paper) -> Bool) -> [Int32] {
    let all = rows(sortedBy: order), numbers = sortedNumbers(all)
    var out: [Int32] = []
    for (r, n) in zip(all, numbers) where test(r.paper) { out.append(n) }
    return out
  }
  private func sortedNumbers(_ all: [Row]) -> [Int32] {
    if let s = sortedNumbers { return s }
    let s = all.compactMap { numberOf[$0.id] }
    sortedNumbers = s
    return s
  }

  /// Whether rows made with `info` would be these: its venues' names and its tags the same.
  public func fits(_ info: LibraryInfo) -> Bool {
    venues == (info.venues ?? [:]) && tagsKnown == Set(info.tags.keys).union(tagCounts.keys).sorted(by: TagName.order)
  }

  /* where a row goes in rows sorted by `order`: ties in the library's order, which is by key, as the full sort leaves them */
  static func place(_ row: Row, in rows: [Row], by order: [KeyPathComparator<Row>]) -> Int {
    func before(_ a: Row, _ b: Row) -> Bool {
      for c in order { let r = c.compare(a, b); if r != .orderedSame { return r == .orderedAscending } }
      return a.id < b.id
    }
    var lo = 0, hi = rows.count
    while lo < hi { let mid = (lo + hi) / 2; if before(rows[mid], row) { lo = mid + 1 } else { hi = mid } }
    return lo
  }

  /* sorted from the library's order, so ties keep it */
  public func rows(sortedBy order: [KeyPathComparator<Row>]) -> [Row] {
    if let s = sorted, s.order == order { return s.rows }
    sortedNumbers = nil
    let r = papers.compactMap { rows[$0.key] }.sorted(using: order)
    sorted = (order, r)
    return r
  }
  public func rows(of shown: [Paper], sortedBy order: [KeyPathComparator<Row>]) -> [Row] {
    let all = rows(sortedBy: order)
    if shown.count == all.count { return all }
    let holds = Set(shown.map(\.key))
    return all.filter { holds.contains($0.id) }
  }
}
