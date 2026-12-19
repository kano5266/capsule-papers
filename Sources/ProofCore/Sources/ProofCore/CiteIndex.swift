// what the citation work reads from a document once rather than once a question, as Zotero's reader reads a paper's
// structure in one pass (zotero/pdf-worker): the reference list, the lines a target can stand on, each page's mentions
import PDFKit

public final class CiteIndex {
    let doc: PDFDocument
    public init(_ doc: PDFDocument) { self.doc = doc }

    /// The reference list (docs/CITATIONS.md), read once.
    public private(set) lazy var list: ReferenceList? = ReferenceList(doc, text: text)
    private var texts: [ObjectIdentifier: CiteFinder.PageText] = [:]
    func text(_ p: PDFPage) -> CiteFinder.PageText {
        if let t = texts[ObjectIdentifier(p)] { return t }
        let t = CiteFinder.PageText(p); texts[ObjectIdentifier(p)] = t; return t
    }

    typealias Line = (page: Int, range: NSRange, text: String)
    private lazy var lines: [Line] = {
        var out: [Line] = []
        for i in 0..<doc.pageCount {
            guard let s = doc.page(at: i)?.string as NSString? else { continue }
            s.enumerateSubstrings(in: NSRange(location: 0, length: s.length), options: .byLines) { sub, r, _, _ in
                if let sub { out.append((i, r, sub)) }
            }
        }
        return out
    }()
    /// The lines a target of a kind can stand on: a superset of what resolve's patterns for the kind match, by what
    /// each needs at a line's start or end. resolve's patterns never cross a line, so matching line by line finds what
    /// matching a page's whole text would.
    private var candidates: [String: [Line]] = [:]
    func candidates(for kind: LinkFinder.Mention.Kind) -> [Line] {
        let key: String, filter: String
        switch kind {
        case .figure: key = "figure"; filter = "^[ \\t]*(?:Figure|Fig\\.|FIGURE|FIG\\.)"
        case .table: key = "table"; filter = "^[ \\t]*(?:Table|TABLE|Tab\\.)"
        case .algorithm: key = "algorithm"; filter = "^[ \\t]*(?:Algorithm|ALGORITHM)"
        case .section: key = "section"; filter = "^[ \\t]*(?:Appendix[ \\t]+)?\\S+[ \\t]+\\p{Lu}"
        case .equation: key = "equation"; filter = "\\)[ \\t]*$"
        case .statement: key = "statement"; filter = "(?i)^[ \\t]*(?:theorem|assumption|example|lemma|proposition|corollary|definition|remark)[ \\t]+"
        case .citation, .cited: return []
        }
        if let known = candidates[key] { return known }
        let re = try! NSRegularExpression(pattern: filter)
        let found = lines.filter { re.firstMatch(in: $0.text, range: NSRange(location: 0, length: ($0.text as NSString).length)) != nil }
        candidates[key] = found
        return found
    }

    /// The numbers a numeric citation stands for, by LinkFinder.numbers(cited:last:).
    func numbers(of m: LinkFinder.Mention) -> [Int]? { LinkFinder.numbers(cited: m.written, last: list?.lastLabel ?? 0) }

    private var mentions: [Int: [LinkFinder.Mention]] = [:]
    func mentions(on i: Int) -> [LinkFinder.Mention] {
        if let known = mentions[i] { return known }
        let found = doc.page(at: i).map(LinkFinder.mentions(on:)) ?? []
        mentions[i] = found
        return found
    }
}
