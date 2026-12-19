// what a link or a mention points to and what its card shows, and a page's marks. PDFKit only, so a command-line
// harness can run it; CiteWork asks it on a copy of the document, off the main thread, and Cite.swift draws the card.
import CryptoKit
import PDFKit

public final class CiteSearch {
    /// A link is found again in the copy by its page and box.
    public enum Ask: Equatable {
        case link(page: Int, bounds: CGRect)
        case mention(page: Int, LinkFinder.Mention)
        public var page: Int { switch self { case .link(let p, _), .mention(let p, _): return p } }
        public var rect: CGRect { switch self { case .link(_, let r): return r; case .mention(_, let m): return m.rect } }
    }
    public struct Jump: Codable {
        public let page: Int; public let point: CGPoint
        public init(page: Int, point: CGPoint) { self.page = page; self.point = point }
    }

    public let doc: PDFDocument, url: URL?
    private var inks: [ObjectIdentifier: LinkFinder.InkMap] = [:]
    private var found: [String: Found?] = [:]
    /// jump: a mention's target; page: the page's label, nil for a citation's reference.
    public typealias Found = (entry: CiteFinder.Entry, jump: Jump?, page: String?)
    public let index: CiteIndex
    /// The references cited in the text, read page by page (Cited.swift).
    public internal(set) var cited: [Cited] = []
    var citedKeys: [String: Int] = [:]
    var citedRead = Set<Int>()
    public init(_ doc: PDFDocument, url: URL? = nil, saving folder: URL? = nil) {
        self.doc = doc; self.url = url; index = CiteIndex(doc)
        if let url, let folder { (savedFile, saved) = Saved.file(for: url, in: folder); read = Saved.stamp(url) }
    }

    /// What was found for a file, kept on disk with the file's size and time and the build that found it; used only
    /// while all three match, so a file written since or a build's new rules find afresh.
    struct Saved: Codable {
        struct Marks: Codable { var mentions: [LinkFinder.Mention]; var links: [[CGRect]] }
        struct Piece: Codable { var page: Int; var rect: CGRect }
        struct Card: Codable { var pieces: [Piece]; var text: String; var mark: CGPoint?; var jump: Jump?; var label: String? }
        var build: String, size: Int, modified: Date
        var marks: [String: Marks] = [:]   // by page number
        var names: [String: Bool] = [:]
        var cards: [String: Card?] = [:]   // by what was asked; nil: nothing found
        var uprights: [String: Int] = [:]   // by page number; 0 for a page read as it is
        static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "none" }
        static func stamp(_ url: URL) -> (size: Int, modified: Date)? {
            guard let a = try? FileManager.default.attributesOfItem(atPath: url.path), let n = a[.size] as? Int, let d = a[.modificationDate] as? Date else { return nil }
            return (n, d)
        }
        /// The file kept for a PDF, and what it holds if it still matches the PDF and this build.
        static func file(for url: URL, in folder: URL) -> (URL, Saved?) {
            let name = SHA256.hash(data: Data(url.standardizedFileURL.path.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
            let file = folder.appendingPathComponent(name + ".json")
            guard let data = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(Saved.self, from: data), let now = stamp(url),
                  s.build == build, s.size == now.size, abs(s.modified.timeIntervalSince(now.modified)) < 0.001 else { return (file, nil) }
            return (file, s)
        }
    }
    private var savedFile: URL?
    private var saved: Saved?
    private var read: (size: Int, modified: Date)?   // the file as it was when this search began: a file written since keeps nothing found here
    private var changed = false
    /// Called by CiteWork once nothing is waiting.
    public func save() {
        guard changed, let file = savedFile, let now = read else { return }
        var s = saved ?? Saved(build: Saved.build, size: now.size, modified: now.modified)
        s.build = Saved.build; s.size = now.size; s.modified = now.modified
        for (i, m) in marked { s.marks[String(i)] = Saved.Marks(mentions: m.mentions, links: m.links) }
        s.names.merge(names) { _, new in new }
        for (k, f) in found { s.cards[k] = f.map(card) }
        for (i, u) in uprights { s.uprights[String(i)] = u ?? 0 }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(s) { try? data.write(to: file, options: .atomic) }
        saved = s; changed = false
    }
    private func card(_ f: Found) -> Saved.Card {
        Saved.Card(pieces: f.entry.pieces.map { Saved.Piece(page: doc.index(for: $0.page), rect: $0.rect) }, text: f.entry.text, mark: f.entry.mark, jump: f.jump, label: f.page)
    }
    private func restored(_ c: Saved.Card) -> Found? {
        let pieces = c.pieces.compactMap { p in doc.page(at: p.page).map { (page: $0, rect: p.rect) } }
        guard pieces.count == c.pieces.count else { return nil }
        return (CiteFinder.Entry(pieces: pieces, text: c.text, mark: c.mark), c.jump, c.label)
    }

    public static func text(of doc: PDFDocument) -> String { (0..<doc.pageCount).map { doc.page(at: $0)?.string ?? "" }.joined(separator: "\u{c}") }

    private var uprights: [Int: Int?] = [:]
    public func upright(onPage i: Int) -> Int? {
        if let known = uprights[i] { return known }
        if let kept = saved?.uprights[String(i)] { let up = kept == 0 ? nil : kept; uprights[i] = up; return up }
        guard let page = doc.page(at: i) else { return nil }
        let up = Sideways.upright(page); uprights[i] = up; changed = true; return up
    }

    private func text(_ p: PDFPage) -> CiteFinder.PageText { index.text(p) }
    private func ink(_ p: PDFPage, _ t: CiteFinder.PageText) -> LinkFinder.InkMap {
        if let m = inks[ObjectIdentifier(p)] { return m }
        let m = LinkFinder.InkMap(p, text: t); inks[ObjectIdentifier(p)] = m; return m
    }

    /// A mention's target is read from the text and taken as a link to it.
    public func find(_ ask: Ask) -> Found? {
        let key = "\(ask)"
        if let known = found[key] { return known }
        if let kept = saved?.cards[key] { let f = kept.flatMap(restored); found[key] = f; return f }
        changed = true
        var out: Found?
        switch ask {
        case .link(let i, let bounds):
            let close = { (r: CGRect) in abs(r.minX - bounds.minX) < 0.01 && abs(r.minY - bounds.minY) < 0.01 && abs(r.width - bounds.width) < 0.01 && abs(r.height - bounds.height) < 0.01 }
            if let page = doc.page(at: i), let a = page.annotations.first(where: { $0.type == "Link" && close($0.bounds) }),
               let e = entry(for: a, on: page) { out = (e.entry, nil, e.page) }
        case .mention(let i, let m) where m.isCited || m.kind == .citation:
            // a citation's entry in the reference list, with no page label
            if let list = index.list, let page = doc.page(at: i), LinkFinder.resolve(m, from: page, index: index) != nil,
               let k = m.isCited ? list.entry(cited: m) : Int(m.label).flatMap(list.entry(number:)) {
                let e = list.entries[k]
                out = (e.card, Jump(page: e.top.page, point: e.top.point), nil)
            }
        case .mention(let i, let m):
            if let page = doc.page(at: i), let t = LinkFinder.resolve(m, from: page, index: index) {
                let a = PDFAnnotation(bounds: m.rect, forType: .link, withProperties: nil)
                a.destination = PDFDestination(page: t.page, at: t.point)
                if let e = entry(for: a, on: page) { out = (e.entry, Jump(page: doc.index(for: t.page), point: t.point), e.page) }
            }
        }
        found[key] = out
        return out
    }
    /// The references of the range a citation's pointer is on (`Mention.pointed`), in its order, those found; nil for
    /// any other ask, or a citation its numbers' rule refuses.
    public func range(_ ask: Ask) -> [Found]? {
        guard case .mention(let i, let m) = ask, m.kind == .citation, !m.pointed.isEmpty, index.numbers(of: m) != nil,
              let numbers = LinkFinder.numbers(cited: m.pointed, last: index.list?.lastLabel ?? 0) else { return nil }
        return numbers.compactMap { find(.mention(page: i, m.citing($0))) }
    }

    private var marked: [Int: (mentions: [LinkFinder.Mention], links: [[CGRect]])] = [:]
    private var names: [String: Bool] = [:]   // whether a mention's kind and label find anything, read once
    /// A page's mentions that find what they name (none standing on one of the PDF's own links), and its links.
    public func marks(onPage i: Int) -> (mentions: [LinkFinder.Mention], links: [[CGRect]]) {
        if let known = marked[i] { return known }
        if let kept = saved?.marks[String(i)] { marked[i] = (kept.mentions, kept.links); return (kept.mentions, kept.links) }
        guard let page = doc.page(at: i) else { return ([], []) }
        changed = true
        if let kept = saved?.names { names.merge(kept) { mine, _ in mine } }
        let out = (LinkFinder.marks(on: page, known: &names, index: index), LinkFinder.linkMarks(on: page, mentions: index.mentions(on: i)))
        marked[i] = out
        return out
    }

    /// A link into the reference list, its entry, with no page label; any other link's cut by its kind, with its page's
    /// label.
    private func entry(for a: PDFAnnotation, on page: PDFPage) -> (entry: CiteFinder.Entry, page: String?)? {
        if let list = index.list, let k = list.entry(for: a, on: page) { return (list.entries[k].card, nil) }
        guard let cut = LinkFinder.cut(for: a, on: page, text: text, ink: ink) else { return nil }
        let p = cut.entry.pieces.first?.page
        return (cut.entry, p.map { $0.label ?? "\(doc.index(for: $0) + 1)" })
    }
}
