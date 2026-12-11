import Foundation
import UniformTypeIdentifiers
import CommonRules

/* a tag not pinned is not a list but a filter over whichever list is open */
public enum Place: Hashable, RawRepresentable {
  case all, recent, starred, noPDF, untagged, people, strays, trash
  case tag(String)

  /* spelt out, not looked up: a RawRepresentable's == compares raw values, so a rawValue that compared places would
     call itself */
  private static let fixed: [String: Place] = ["all": .all, "recent": .recent, "starred": .starred, "noPDF": .noPDF,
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
    case .noPDF: !p.hasPDF
    case .untagged: p.tags.isEmpty
    case .tag(let t): p.carries(t)
    }
  }
  public var tag: String? { if case .tag(let t) = self { t } else { nil } }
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

/* what the columns show and sort by is worked out as the row is made: worked out at every redraw and every comparison
   of a sort, it is most of a list switch's time in a large library */
public struct Row: Identifiable {
  public let id: String
  public let paper: Paper
  public let file: String?
  public let children: [Row]?
  public let venueName: String
  let fileDay: String     /* a file's: the day it came into the folder */
  public let title, authors, year, venue, added, tagNames, key, type, ident: String
  public let fileCount, starredSort, readingSort: Int

  public init(id: String, paper: Paper, file: String?, children: [Row]?, venueName: String = "", fileDay: String = "") {
    self.id = id; self.paper = paper; self.file = file; self.children = children; self.venueName = venueName; self.fileDay = fileDay
    let own = file == nil
    title = file ?? paper.title
    if let file {
      authors = [Row.role(file, paper.key), paper.marked.contains(file) ? String(localized: "marked up", comment: "a PDF that differs from its original") : ""].filter { !$0.isEmpty }.joined(separator: " · ")
    } else {
      authors = paper.shortAuthors
    }
    year = own ? paper.year : ""
    venue = own ? venueName : ""
    added = own ? paper.added : fileDay
    fileCount = own ? paper.files.count : 0
    tagNames = own ? paper.tags.joined(separator: ", ") : ""
    starredSort = own && paper.starred ? 1 : 0
    readingSort = own ? [nil, .read, .toRead].firstIndex(of: paper.reading) ?? 0 : 0   /* To Read last, so first when descending */
    key = own ? paper.key : ""
    type = own ? paper.entry.type : ""
    ident = own ? (paper.entry["doi"] ?? paper.arXiv.map { "arXiv:\($0)" } ?? "") : ""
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

  public init() {}
  /* `reusing`: a paper the same as there keeps its row; `changed`: the papers whose files may have come or gone */
  /* `concurrent` needs a fileDay safe on any thread */
  public init(_ papers: [Paper], info: LibraryInfo, reusing old: Catalog? = nil, changed: Set<String> = [], concurrent: Bool = false, fileDay: (String, String) -> String) {
    self.papers = papers
    byKey = Dictionary(papers.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
    let venues = info.venues ?? [:]
    let same = old.map { $0.venues == venues } ?? false
    self.venues = venues
    func row(_ p: Paper) -> Row {
      if same, !changed.contains(p.key), let r = old?.rows[p.key], r.paper == p { return r }
      return Row(id: p.key, paper: p, file: nil,
                 children: p.files.isEmpty ? nil : p.files.map { f in Row(id: "\(p.key)/\(f)", paper: p, file: f, children: nil, fileDay: fileDay(p.key, f)) },
                 venueName: p.venueShown(own: venues))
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
    for p in papers { for t in Set(p.tags.flatMap(TagName.paths)) { counts[t, default: 0] += 1 } }
    tagCounts = counts
    tagsKnown = Set(info.tags.keys).union(counts.keys).sorted(by: TagName.order)
    listCounts = Dictionary(uniqueKeysWithValues: [Place.all, .recent, .starred, .noPDF, .untagged].map { l in (l, papers.filter(l.holds).count) })
  }

  /* sorted from the library's order, so ties keep it */
  public func rows(sortedBy order: [KeyPathComparator<Row>]) -> [Row] {
    if let s = sorted, s.order == order { return s.rows }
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
