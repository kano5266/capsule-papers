/* a document's name says what it is to the paper. Whether a PDF is a preprint is the file's own fact, read from its
   first page, never the record's: a paper recorded as arXiv's may come as its camera-ready. A document's original is
   kept before a reader first gets it: a reader writes its marks into the file and does not say when */
import Foundation
import PDFKit
import CommonPDF

public enum Documents {
  public enum Role: String, CaseIterable {
    case paper = "", preprint, slides, poster, supplement, code, other
    public var label: String {
      switch self {
      case .paper: String(localized: "Paper")
      case .preprint: String(localized: "Preprint")
      case .slides: String(localized: "Slides", comment: "a document's role: a talk's slides")
      case .poster: String(localized: "Poster")
      case .supplement: String(localized: "Supplement")
      case .code: String(localized: "Code")
      case .other: String(localized: "Other", comment: "none of the others: a document's role, a paper's type")
      }
    }
    var anyFile: Bool { self != .paper && self != .preprint }
  }
  public static func roles(for file: String) -> [Role] { isPDF(file) ? Role.allCases : Role.allCases.filter(\.anyFile) }
  public static func ext(_ file: String) -> String { URL(fileURLWithPath: file).pathExtension }

  static let preprints = ["arxiv", "ssrn", "preprint"]
  /* not for other, which setRole names */
  public static func file(_ role: Role, key: String, ext: String = "pdf") -> String {
    role == .paper ? "\(key).pdf" : "\(key).\(role.rawValue)" + (ext.isEmpty ? "" : ".\(ext)")
  }
  public static func files(_ role: Role, key: String, ext: String = "pdf") -> [String] {
    role == .preprint ? preprints.map { "\(key).\($0).pdf" } : [file(role, key: key, ext: ext)]
  }
  /* nil for the note or an original */
  public static func role(of file: String, key: String) -> Role? {
    guard file != note(key), !isOriginal(file) else { return nil }
    let e = ext(file)
    /* <key>.<role> bare too: a folder's (macOS reads its role as an extension) */
    return roles(for: file).first { $0 != .other && (files($0, key: key, ext: e).contains(file) || ($0.anyFile && file == "\(key).\($0.rawValue)")) } ?? .other
  }

  public static func original(of file: String) -> String { file.lowercased().hasSuffix(".pdf") ? String(file.dropLast(4)) + ".orig.pdf" : file + ".orig" }
  static func isOriginal(_ file: String) -> Bool { file.lowercased().hasSuffix(".orig.pdf") }
  public static func document(ofOriginal file: String) -> String { String(file.dropLast(".orig.pdf".count)) + ".pdf" }
  public static func note(_ key: String) -> String { "\(key).md" }
  public static func isPDF(_ file: String) -> Bool { file.lowercased().hasSuffix(".pdf") }

  /* a poster is often saved at A4 or Letter and a paper is almost never one page; 1700 pt is past A2. arXiv's stamp
     tells a preprint whatever else the page says: authors post their camera-ready there. Nil: the paper as published or
     a supplement. Wrong for a one-page abstract, slides printed as handouts and an unmarked draft, which Use As puts
     right */
  public static func guess(_ data: Data) -> Role? { mark(data).map { preprints.contains($0) ? .preprint : Role(rawValue: $0)! } }
  public static func mark(_ data: Data) -> String? {
    guard let doc = SpaceWidths.document(data: data), let first = doc.page(at: 0) else { return nil }
    let size = first.bounds(for: .mediaBox).size
    if doc.pageCount == 1 || max(size.width, size.height) > 1700 { return "poster" }
    if size.width > size.height * 1.2 { return "slides" }
    let text = first.string ?? ""
    func has(_ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
    if has(#"arXiv:\s?(\d{4}\.\d{4,5}|[a-z\-]+(\.[A-Z]{2})?/\d{7})(v\d+)?\s*\[[a-zA-Z.\-]+\]"#) { return "arxiv" }
    if has(#"(?i)electronic\s+copy\s+available\s+at:?\s*(https?://)?(papers\.)?ssrn\.com"#) { return "ssrn" }
    if submission.contains(where: has) { return "preprint" }
    return nil
  }
  public static let submission = [
    #"Under\s+review\s+(as|by|at)\b"#, #"Preprint\.\s+(Under\s+review|Work\s+in\s+progress)"#, #"Submitted\s+to\s[\s\S]{0,160}?Do\s+not\s+distribute"#,
    #"Paper\s+under\s+double-blind\s+review"#, #"(?i)Anonymous\s+(Authors?\b|Author\(s\)|submission\b)"#, #"Anonymous\s+[A-Z]+\s+submission"#,
  ]

  public static func name(for data: Data, key: String, files: [String]) -> String {
    let paper = file(.paper, key: key), m = mark(data), named = m.map { "\(key).\($0).pdf" }
    if let named, preprints.contains(m!), !files.contains(named) { return named }
    if m.map(preprints.contains) != true, !files.contains(paper) { return paper }
    if let named, !files.contains(named) { return named }
    return Names.free(nil, { "\(key).\($0).pdf" }, taken: files.contains)
  }

  /* a DOI on a paper that has none may be one the page cites */
  public enum Fit: Equatable { case paper, other(title: String?, id: String), unknown }
  public static func fit(_ r: Evidence, to p: Paper) -> Fit {
    if Same.pdf(r, arXiv: p.arXiv, doi: p.doi, title: BibTeX.plain(p.title)) { return .paper }
    if let a = r.arxiv { return .other(title: r.title, id: "arXiv:\(a)") }
    if let d = r.doi, p.doi != nil { return .other(title: r.title, id: d) }
    return .unknown
  }

  public static func free(_ name: String, in files: [String]) -> String {
    guard files.contains(name) else { return name }
    let url = URL(fileURLWithPath: name), base = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
    return Names.free(nil, { "\(base) \($0).\(ext)" }, taken: files.contains)
  }
}

public enum Names {
  public static func free(_ first: String?, _ numbered: (Int) -> String, taken: (String) -> Bool) -> String {
    if let first, !taken(first) { return first }
    var n = 2
    while taken(numbered(n)) { n += 1 }
    return numbered(n)
  }
}

extension Library {
  /* copyItem keeps the dates, so a document opened and closed unchanged is not counted as marked up */
  public func keepOriginal(_ key: String, _ file: String) {
    wrote(key)
    guard Documents.isPDF(file), !Documents.isOriginal(file) else { return }
    let dir = folder(key), doc = dir.appendingPathComponent(file), orig = dir.appendingPathComponent(Documents.original(of: file))
    let fm = FileManager.default
    guard fm.fileExists(atPath: doc.path), !fm.fileExists(atPath: orig.path) else { return }
    try? fm.copyItem(at: doc, to: orig)
  }

  public static func marked(_ doc: URL, _ orig: URL) -> Bool {
    let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
    guard let a = try? doc.resourceValues(forKeys: keys), let b = try? orig.resourceValues(forKeys: keys) else { return false }
    if a.fileSize != b.fileSize { return true }
    guard let ma = a.contentModificationDate, let mb = b.contentModificationDate else { return false }
    return ma.timeIntervalSince(mb) > 1
  }

  /* false when the name is taken */
  @discardableResult public func setRole(_ key: String, _ file: String, _ role: Documents.Role) -> Bool {
    wrote(key)
    guard Documents.role(of: file, key: key) != role else { return true }
    guard Documents.roles(for: file).contains(role) else { return false }
    let dir = folder(key), fm = FileManager.default
    let e = paper(key)?.folders.contains(file) == true ? "" : Documents.ext(file)   /* a folder named <key>.<role>, no extension */
    func taken(_ n: String) -> Bool { fm.fileExists(atPath: dir.appendingPathComponent(n).path) }
    let to: String
    if role == .other {
      let dot = e.isEmpty ? "" : ".\(e)"
      let first = Documents.isPDF(file) || e == "md" || e == "bib" ? nil : "\(key)\(dot)"   /* never the paper's, the note's or the record's */
      to = Names.free(first, { "\(key).\($0)\(dot)" }, taken: taken)
    } else {
      let mark = role == .preprint ? (try? Data(contentsOf: dir.appendingPathComponent(file))).flatMap(Documents.mark) : nil
      to = mark.flatMap { Documents.preprints.contains($0) ? "\(key).\($0).pdf" : nil } ?? Documents.file(role, key: key, ext: e)
    }
    guard !taken(to) else { return false }
    do {
      try fm.moveItem(at: dir.appendingPathComponent(file), to: dir.appendingPathComponent(to))
      let orig = dir.appendingPathComponent(Documents.original(of: file))
      if fm.fileExists(atPath: orig.path) { try? fm.moveItem(at: orig, to: dir.appendingPathComponent(Documents.original(of: to))) }
    } catch { return false }
    load()
    return true
  }
}
