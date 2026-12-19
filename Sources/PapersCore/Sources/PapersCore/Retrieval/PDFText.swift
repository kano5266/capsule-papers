/* read through PDFKit and Core Text, which the iPad has too */
import Foundation
import PDFKit
import CoreText
import CommonPDF

extension Evidence {

  public init(pdf data: Data) {
    guard let doc = SpaceWidths.document(data: data) else { self.init(); return }
    var text = ""
    for i in 0..<min(doc.pageCount, 2) { text += (doc.page(at: i)?.string ?? "") + "\n" }
    /* arXiv's stamp in the margin ("arXiv:2309.16598v3 [stat.ML] 28 Feb 2024") before any DOI, which may be one cited */
    let arxiv = Lookup.arxivID(in: text, strict: true)
    let found = arxiv == nil ? Lookup.pageDOI(in: text) : nil
    let meta = (doc.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let firstLine = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
      .first { $0.count > 12 && !$0.lowercased().hasPrefix("arxiv:") }
    let title = (meta.map { $0.count > 8 && !$0.lowercased().hasSuffix(".pdf") && !$0.lowercased().hasPrefix("microsoft word") } ?? false)
      ? meta : Self.typesetTitle(doc.page(at: 0)) ?? firstLine
    /* a book's ISBN is on its copyright page; a paper's first page names its proceedings' (ACM's footer) */
    let isbn = arxiv == nil && found == nil ? (1..<min(doc.pageCount, 10)).lazy.compactMap { doc.page(at: $0)?.string.flatMap(Lookup.isbn(in:)) }.first : nil
    self.init(doi: found, arxiv: arxiv, isbn: isbn, title: title,
              unconfirmed: Set([found.map { _ in Id.doi }, isbn.map { _ in Id.isbn }].compactMap { $0 }), firstPage: doc.page(at: 0)?.string ?? "",
              venue: Venues.line(doc.page(at: 0)?.string ?? ""))
    keywords = Self.keywords(doc, text: text)
  }

  /* typesetTitle: a venue line or running head above a title is set smaller ("Published as a conference paper at ICLR
     2019"), a footnote mark in another size, arXiv's stamp in the margin larger; a publisher's banner set larger
     (Elsevier's journal name) is taken for the title, which is why a PDF's own title comes first */
  /* a value with a colon is a submission's area (AAAI's and IJCAI's "Machine Learning: Interpretability"); ACM's CCS
     Concepts are a classification; a line runs on only when it looks wrapped, as the authors' block may be set beside
     it in two columns; a heading alone with a keyword a line below is Elsevier's way */
  public static func keywords(_ doc: PDFDocument, text: String) -> [String] {
    let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
    let head = try! NSRegularExpression(pattern: "^(keywords|key words|index terms|additional key words and phrases)\\b[\\s:.\\-\u{2013}\u{2014}]*", options: .caseInsensitive)
    let stop = try! NSRegularExpression(pattern: "^(((1|i)\\.?\\s+)?introduction\\b|acm reference format|ccs concepts|abstract\\b|\\d+(\\.\\d+)*\\.?\\s+\\p{Lu})", options: .caseInsensitive)
    func matches(_ r: NSRegularExpression, _ s: String) -> NSTextCheckingResult? { r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) }
    let separators = CharacterSet(charactersIn: ",;\u{00B7}\u{2022}")
    func listed(_ s: String) -> Bool { s.rangeOfCharacter(from: separators) != nil }
    var values: [String] = []
    if let i = lines.firstIndex(where: { matches(head, $0) != nil }), let m = matches(head, lines[i]) {
      let rest = String(lines[i][Range(m.range, in: lines[i])!.upperBound...])
      let next = Array(lines[(i + 1)...].prefix(8).prefix { !$0.isEmpty && matches(stop, $0) == nil })
      if rest.isEmpty, let first = next.first, !listed(first) {
        values = next.prefix { $0.split(separator: " ").count <= 6 && !$0.hasSuffix(".") }
      } else {
        var said = rest.isEmpty ? next.first ?? "" : rest
        for l in next.dropFirst(rest.isEmpty ? 1 : 0) {
          let ends = said.hasSuffix("-") || said.last.map { separators.contains($0.unicodeScalars.first!) } == true
          guard !l.contains(":"), ends || listed(l) || l.first?.isLowercase == true else { break }
          said += said.hasSuffix("-") ? l : " " + l
        }
        /* a PDF's text may run the next heading into the line: "… Diffusion 1. Introduction" */
        if let r = said.range(of: "\\s+(1\\.?|I\\.)\\s+introduction\\b.*$", options: [.regularExpression, .caseInsensitive]) { said.removeSubrange(r) }
        values = said.components(separatedBy: separators)
      }
    }
    func kept(_ v: [String]) -> [String] {
      var seen = Set<String>()
      return v.map { $0.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "."))) }
        .filter { (2...80).contains($0.count) && !$0.contains(":") && seen.insert($0.lowercased()).inserted }
        .prefix(12).map { $0 }
    }
    if !kept(values).isEmpty { return kept(values) }
    let meta = doc.documentAttributes?[PDFDocumentAttribute.keywordsAttribute]
    let given = (meta as? [String] ?? (meta as? String).map { [$0] } ?? []).filter { !$0.contains(":") }
    let split = given.contains { $0.contains(";") } ? CharacterSet(charactersIn: ";") : CharacterSet(charactersIn: ",;")
    return kept(given.flatMap { $0.components(separatedBy: split) })
  }

  static func typesetTitle(_ page: PDFPage?) -> String? {
    guard let s = page?.attributedString else { return nil }
    let text = s.string as NSString
    var lines: [(text: String, size: CGFloat, letters: Int)] = []
    text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: .byLines) { line, range, _, _ in
      guard let line = line?.trimmingCharacters(in: .whitespaces), line.filter(\.isLetter).count >= 3,
            !line.lowercased().hasPrefix("arxiv:") else { return }
      var letters: [CGFloat: Int] = [:]
      s.enumerateAttribute(.font, in: range) { v, r, _ in
        guard let v, CFGetTypeID(v as AnyObject) == CTFontGetTypeID() else { return }
        letters[(CTFontGetSize(v as! CTFont) * 10).rounded() / 10, default: 0] += text.substring(with: r).filter(\.isLetter).count
      }
      if let size = letters.max(by: { $0.value < $1.value })?.key { lines.append((line, size, letters.values.reduce(0, +))) }
    }
    let common = Dictionary(lines.map { ($0.size, $0.letters) }, uniquingKeysWith: +)
      .max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key
    guard let largest = lines.map(\.size).max(), let common, largest > common + 0.5,
          let first = lines.firstIndex(where: { $0.size >= largest - 0.5 }) else { return nil }
    var title = ""
    for l in lines[first...].prefix(4) {
      guard l.size >= largest - 0.5 else { break }
      title += title.isEmpty || title.hasSuffix("-") ? l.text : " " + l.text
    }
    return title.isEmpty ? nil : title
  }
}
