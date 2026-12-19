// A paper's reference list, read once from its pages' characters: where it stands, its columns, its entries, each
// entry's label or author-year key and its box, and which entry a citation finds. docs/CITATIONS.md is the model.
// PDFKit only, so tools/citations.sh and tools/links.sh run it with no window.
import PDFKit

public final class ReferenceList {
    public struct Entry {
        /// One piece a column the entry stands in, padded as a card shows it.
        public let pieces: [(page: PDFPage, rect: CGRect)]
        public let text: String
        /// A numbered list's number.
        public let label: Int?
        /// Where a jump to it lands: its first line's top left.
        public let top: (page: Int, point: CGPoint)
        let key: Key?
        /// The first line's box and column, for a link's target.
        let first: (page: Int, rect: CGRect, column: Int)
        public var card: CiteFinder.Entry { CiteFinder.Entry(pieces: pieces, text: text) }
    }
    /// What an author-year citation is matched on: the first author's surname, the names before the year (to count them
    /// and find the last), and how the entry opens.
    struct Key { let surname: String; let count: Int; let authors: String; let form: Form }
    enum Form { case surname, initials, label }

    struct Line {
        let page: Int, column: Int, rect: CGRect, text: String
        /// Set across a page of two columns.
        var across = false
    }
    struct Layout {
        /// nil on a page of one column; else the gutter's middle.
        let split: CGFloat?
        func column(_ x: CGFloat) -> Int { split.map { x < $0 ? 0 : 1 } ?? 0 }
    }

    let doc: PDFDocument
    public let entries: [Entry]
    let numbered: Bool
    private let byLabel: [Int: Int]
    private let layouts: [Int: Layout]
    /// The list's pages, each with the span its lines take in each column (for whether a target lies in the list).
    private let spans: [Int: [Int: ClosedRange<CGFloat>]]
    let pitch: CGFloat
    /// The largest number of a numbered list, 0 for one with none.
    public let lastLabel: Int

    public init?(_ doc: PDFDocument, text: (PDFPage) -> CiteFinder.PageText) {
        self.doc = doc
        var layouts: [Int: Layout] = [:]
        func layout(_ i: Int) -> Layout {
            if let known = layouts[i] { return known }
            let l = doc.page(at: i).map { Self.layout(text($0), $0) } ?? Layout(split: nil)
            layouts[i] = l
            return l
        }
        var cache: [Int: [Line]] = [:]
        func lines(_ i: Int) -> [Line] {
            if let known = cache[i] { return known }
            let ls = doc.page(at: i).map { Self.lines(text($0), $0, i, layout(i)) } ?? []
            cache[i] = ls
            return ls
        }
        guard let start = Self.start(doc, lines: lines) else { return nil }
        let furniture = Self.furniture(doc)

        // the list's lines in reading order, from the line after its start to the next heading
        var size: CGFloat?
        func read(from start: (page: Int, line: Line, heading: Bool)) -> [Line] {
        var body: [Line] = []
        for i in start.page..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            let here = lines(i)
            let all = here.filter { !furniture($0, page, here) }
            // on a page of two columns, text set across it is not the list's (Grigoryeva's list under the text)
            var ls = all.filter { !($0.across && !(i == start.page && $0.text == start.line.text)) }
            if i > start.page, let size, all.contains(where: \.across) {
                // text set across breaks a page into bands; the list goes on in the first set in its own size (a
                // figure's labels come before it)
                let across = all.filter(\.across).map(\.rect.midY)
                func band(_ l: Line) -> Int { across.filter { $0 > l.rect.midY }.count }
                let bands = Dictionary(grouping: ls, by: band)
                if let first = bands.keys.sorted().first(where: { b in
                    let ss = bands[b]!.prefix(9).map { LinkFinder.fontSize(page, $0.rect) }.sorted()
                    return abs(ss[ss.count / 2] - size) <= size * 0.1
                }) { ls = ls.filter { band($0) >= first } }
            }
            if i > start.page, let size {
                // a later page's figure or table, set smaller, is not the list's: a column holds it from its first line
                // in the list's size or larger (a heading that ends it) to its last, and a page holding none ends it
                let fits = ls.map { LinkFinder.fontSize(page, $0.rect) >= size * 0.85 }
                var kept: [Line] = []
                for c in Set(ls.map(\.column)).sorted() {
                    let ks = ls.indices.filter { ls[$0].column == c }
                    guard let a = ks.first(where: { fits[$0] }), let b = ks.last(where: { fits[$0] }) else { continue }
                    kept += ks.filter { $0 >= a && $0 <= b }.map { ls[$0] }
                }
                if kept.isEmpty { break }
                ls = kept
            }
            guard i == start.page else { body += ls; continue }
            // a later column on the start page holds the list from the start's height down when its text breaks there
            // (a list set under a rule across the page); else from its top
            let h = start.line.rect.height
            let after = ls.drop { !($0.column == start.line.column && abs($0.rect.minY - start.line.rect.minY) < 0.5 && $0.text == start.line.text) }.dropFirst(start.heading ? 1 : 0)
            var cut: Set<Int> = []
            for c in Set(after.map(\.column)) where c > start.line.column {
                let col = after.filter { $0.column == c }
                if let k = col.firstIndex(where: { abs($0.rect.maxY - start.line.rect.maxY) < h * 1.5 }), k > col.startIndex,
                   col[col.index(before: k)].rect.minY - col[k].rect.maxY > h * 1.5 {
                    for l in col[..<k] { cut.insert(l.rect.minY.hashValue ^ l.text.hashValue) }
                }
            }
            // and from the band the start is in: a table set across the page above it is not the list's
            let across = all.filter { $0.across && $0.text != start.line.text }.map(\.rect.midY)
            func band(_ l: Line) -> Int { across.filter { $0 > l.rect.midY }.count }
            let first = band(start.line)
            body += after.filter { !cut.contains($0.rect.minY.hashValue ^ $0.text.hashValue) && band($0) >= first }
            let ss = body.prefix(15).map { LinkFinder.fontSize(page, $0.rect) }.filter { $0 > 0 }.sorted()
            if size == nil, !ss.isEmpty { size = ss[ss.count / 2] }
        }
        return Self.hung(Self.ended(body, doc))
        }
        var body = read(from: start)
        // a numbered list goes on where a later line opens with the number after its last (Nature's Methods references,
        // under no heading)
        while let last = body.last, let n = Self.sequence(body).last, n > 1,
              let next = Self.continuation(of: n, after: last, lines: lines, pages: doc.pageCount) {
            let more = read(from: (next.page, next, false))
            guard !more.isEmpty else { break }
            body += [next] + more
        }
        // a list under its heading may hold one entry; one found by its labels holds two at least
        guard body.count >= (start.heading ? 1 : 2) else { return nil }

        // entries set apart one way for the whole list
        let gaps = zip(body, body.dropFirst()).filter { $0.page == $1.page && $0.column == $1.column }.map { $0.rect.midY - $1.rect.midY }.filter { $0 > 2 }.sorted()
        let pitch = gaps.isEmpty ? 12 : gaps[gaps.count / 4]
        self.pitch = pitch
        let labelled = body.compactMap { Self.number($0.text) }
        let numbered = labelled.contains(1) && (labelled.contains(2) || labelled == [1] && start.heading) && labelled.count * 3 >= body.count / 4
        let keyed = !numbered && body.filter { Self.keyLabel.firstMatch(in: $0.text, range: NSRange(location: 0, length: ($0.text as NSString).length)) != nil }.count >= 3
        // a column's edge: where most of its lines open, its labels counted
        var edges: [String: CGFloat] = [:]
        for g in Dictionary(grouping: body, by: { "\($0.page) \($0.column)" }) {
            let xs = g.value.filter { $0.text.count > 4 }.map(\.rect.minX).sorted()
            edges[g.key] = xs.first ?? 0
        }
        func edge(_ l: Line) -> CGFloat { edges["\(l.page) \(l.column)"] ?? l.rect.minX }
        let indented = body.filter { $0.rect.minX > edge($0) + 4 && $0.rect.minX < edge($0) + 40 }.count
        let hangs = !numbered && !keyed && indented * 6 >= body.count
        // set apart by space: an entry is ten lines at most, so a list so set has a gap every ten lines; one with
        // neither hang nor space is told by its words alone
        let spaced = zip(body, body.dropFirst()).filter { $0.page == $1.page && $0.column == $1.column && $0.rect.midY - $1.rect.midY > pitch * 1.12 }.count * 10 >= body.count

        var groups: [[Line]] = []
        var lastNumber = 0
        for (k, l) in body.enumerated() {
            let before = k > 0 ? body[k - 1] : nil
            var opens: Bool
            if numbered {
                if let n = Self.number(l.text), groups.isEmpty || n > lastNumber && n <= lastNumber + 3 { opens = true; lastNumber = n } else { opens = false }
            } else if keyed {
                opens = Self.keyLabel.firstMatch(in: l.text, range: NSRange(location: 0, length: (l.text as NSString).length)) != nil
            } else if hangs {
                opens = l.rect.minX <= edge(l) + 2.5
            } else if spaced, let b = before, b.page == l.page, b.column == l.column {
                opens = b.rect.midY - l.rect.midY > pitch * 1.12
            } else {
                // a column's first line, or any line in a list set flush: an entry when it opens as one after a sentence's end
                opens = before.map { Self.endsSentence($0.text) } ?? true && Self.opensEntry(l.text)
            }
            if opens || groups.isEmpty { groups.append([l]) } else { groups[groups.count - 1].append(l) }
        }

        var entries: [Entry] = []
        for g in groups {
            var pieces: [(page: PDFPage, rect: CGRect)] = []
            var run: [Line] = []
            func close() {
                guard let f = run.first, let p = doc.page(at: f.page) else { return }
                var r = Self.pad(run, pitch)
                // from the column's edge, so a hanging entry's lines stay indented under its first
                let x = edge(f) - 6
                if x < r.minX { r.size.width += r.minX - x; r.origin.x = x }
                pieces.append((p, r)); run = []
            }
            for l in g {
                if let f = run.first, f.page != l.page || f.column != l.column { close() }
                run.append(l)
            }
            close()
            let f = g[0], texts = g.map(\.text)
            let joined = CiteFinder.joined(texts)
            entries.append(Entry(pieces: pieces, text: joined, label: numbered ? Self.number(f.text) : nil,
                                 top: (f.page, CGPoint(x: f.rect.minX, y: f.rect.maxY + 1)), key: Self.key(joined, numbered: numbered),
                                 first: (f.page, f.rect, f.column)))
        }
        self.entries = entries
        self.numbered = numbered
        var byLabel: [Int: Int] = [:]
        for (k, e) in entries.enumerated() { if let n = e.label, byLabel[n] == nil { byLabel[n] = k } }
        self.byLabel = byLabel
        lastLabel = byLabel.keys.max() ?? 0
        self.layouts = layouts
        var spans: [Int: [Int: ClosedRange<CGFloat>]] = [:]
        for l in body {
            let lo = l.rect.minY, hi = l.rect.maxY
            let s = spans[l.page]?[l.column].map { min($0.lowerBound, lo)...max($0.upperBound, hi) } ?? lo...hi
            spans[l.page, default: [:]][l.column] = s
        }
        self.spans = spans
    }

   // ---------- what a citation finds ----------

    /// The entry numbered `n`.
    public func entry(number n: Int) -> Int? { byLabel[n] }

    /// The entry a target lands on: in the column holding `left` (each column, with no left), the first entry whose
    /// first line stands at or under `top`, the target no more than three lines above it. With two to choose from, the
    /// one whose surname `words` names.
    public func entry(page: Int, top: CGFloat, left: CGFloat?, words: String = "") -> Int? {
        guard let cols = spans[page] else { return nil }
        let layout = layouts[page] ?? Layout(split: nil)
        // natbib's anchor stands up to 20 points left of its entry, in the gutter
        let columns = left.map { [layout.column($0 + 30)] } ?? Array(cols.keys).sorted()
        var found: [Int] = []
        for c in columns {
            guard let span = cols[c], top >= span.lowerBound - 2, top <= span.upperBound + pitch * 3 else { continue }
            // the first entry whose first line's top is at or under the target's (anchors stand 2 to 5 points above)
            let here = entries.indices.filter { entries[$0].first.page == page && entries[$0].first.column == c && entries[$0].first.rect.maxY <= top + 1 }
            guard let k = here.max(by: { entries[$0].first.rect.maxY < entries[$1].first.rect.maxY }),
                  top - entries[k].first.rect.maxY <= pitch * 3 else { continue }
            found.append(k)
        }
        if found.count > 1 {
            let w = LinkFinder.fold(words)
            let named = found.filter { k in entries[k].key.map { !$0.surname.isEmpty && w.contains(LinkFinder.fold($0.surname)) } ?? false }
            if named.count == 1 { return named[0] }
            // natbib's year, a link of its own to the anchor its names link to
            guard let year = words.range(of: "(19|20)\\d\\d[a-z]?", options: .regularExpression).map({ String(words[$0]) }) else { return nil }
            let dated = found.filter { entries[$0].text.contains(year) }
            return dated.count == 1 ? dated[0] : nil
        }
        return found.first
    }

    /// The entry one of the PDF's own links finds: a numbered list's entry by the number the link's text is; else by
    /// its target.
    public func entry(for a: PDFAnnotation, on page: PDFPage) -> Int? {
        let written = (page.selection(for: a.bounds)?.string ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "[]() \n\t,;"))
        guard let d = LinkFinder.destination(of: a) else { return nil }
        let target = doc.index(for: d.page)
        guard spans[target] != nil else { return nil }
        if numbered, let n = Int(written), let k = byLabel[n] { return k }
        guard let top = d.top else { return nil }
        return entry(page: target, top: top, left: d.left, words: written)
    }

    /// Whether a box on a page stands inside one of the list's entries: the list's own labels are no citations.
    public func holds(page i: Int, _ r: CGRect) -> Bool {
        entries.contains { $0.pieces.contains { doc.index(for: $0.page) == i && $0.rect.insetBy(dx: 0, dy: 1).intersects(r) } }
    }

    /// AAAI's style forbids hyperref, so the entry is matched in the text: its first author the surname, its text
    /// holding the year, as many authors as the citation names. A tie, or none of several fitting, finds nothing, as
    /// Zotero refuses a tie rather than guess.
    public func entry(cited m: LinkFinder.Mention) -> Int? {
        // in a numbered list the numbers are the citations
        guard case let .cited(surname, last, named, year) = m.kind, !numbered else { return nil }
        let yearRe = try! NSRegularExpression(pattern: "\\b" + NSRegularExpression.escapedPattern(for: year) + (year.last!.isLetter ? "" : "(?![a-z])"))
        var candidates: [(k: Int, fits: Bool)] = []
        for (k, e) in entries.enumerated() {
            guard let key = e.key, yearRe.firstMatch(in: e.text, range: NSRange(location: 0, length: (e.text as NSString).length)) != nil else { continue }
            // compared folded (case, accents, hyphens: a small-caps list, "R´enyi", "Santos-Rodriguez" broken at a line's end)
            let first = LinkFinder.fold(key.surname)
            guard !first.isEmpty, first == LinkFinder.fold(surname) || first.hasSuffix(LinkFinder.fold(surname)) else { continue }
            let fits = named == 0 ? key.count >= 3 : key.count == named && (last.map { LinkFinder.fold(key.authors).contains(LinkFinder.fold($0)) } ?? true)
            candidates.append((k, fits))
        }
        let fitting = candidates.filter(\.fits)
        return (candidates.count == 1 ? candidates.first : fitting.count == 1 ? fitting.first : nil)?.k
    }

   // ---------- reading the list ----------

    static let heading = try! NSRegularExpression(pattern: "^[^\\p{L}\\d]*(?:\\d+\\.?\\s*)?(?:References|REFERENCES|Bibliography|BIBLIOGRAPHY|Literature Cited|LITERATURE CITED|Works Cited)[\\s.:]*$")
    static let numberLabel = try! NSRegularExpression(pattern: "^\\[(\\d{1,4})\\]|^\\((\\d{1,4})\\)\\s*\\S|^(\\d{1,4})\\.(?:\\s|\\p{Lu})")
    /// IJCAI's "[Alvarez Melis and Jaakkola, 2018]".
    static let keyLabel = try! NSRegularExpression(pattern: "^\\[[^\\]]{2,80}?(?:19|20)\\d{2}[a-z]?\\]")

    static func number(_ t: String) -> Int? {
        guard let m = numberLabel.firstMatch(in: t, range: NSRange(location: 0, length: (t as NSString).length)) else { return nil }
        for g in 1...3 where m.range(at: g).location != NSNotFound { return Int((t as NSString).substring(with: m.range(at: g))) }
        return nil
    }

    /// The start: the last heading line reading as a list's; else the last line opening with the number 1 that a line
    /// opening with 2 follows (revtex's list, under no heading; Nature's). Pages are read from the end, and with no
    /// heading every page is: PDFKit's own lines may run a heading into the other column's line.
    private static func start(_ doc: PDFDocument, lines: (Int) -> [Line]) -> (page: Int, line: Line, heading: Bool)? {
        for i in stride(from: doc.pageCount - 1, through: 0, by: -1) {
            if let l = lines(i).last(where: { heading.firstMatch(in: $0.text, range: NSRange(location: 0, length: ($0.text as NSString).length)) != nil }) { return (i, l, true) }
        }
        var two = false
        for i in stride(from: doc.pageCount - 1, through: 0, by: -1) {
            for l in lines(i).reversed() {
                guard let n = number(l.text) else { continue }
                if n == 2 { two = true } else if n == 1, two { return (i, l, false) }
            }
        }
        return nil
    }

    /// A numbered list whose labels hang ends at a line standing at the labels' edge with none (Nature's
    /// "Acknowledgements" after its references).
    static func hung(_ body: [Line]) -> [Line] {
        let labelled = body.filter { number($0.text) != nil }
        guard labelled.count >= 3 else { return body }
        var edges: [String: CGFloat] = [:]
        for l in labelled { let k = "\(l.page) \(l.column)"; edges[k] = min(edges[k] ?? .infinity, l.rect.minX) }
        func edge(_ l: Line) -> CGFloat? { edges["\(l.page) \(l.column)"] }
        // an entry's second line
        let second = zip(body, body.dropFirst()).filter { number($0.text) != nil && number($1.text) == nil && $0.page == $1.page && $0.column == $1.column }.map(\.1)
        guard second.count >= 3, second.filter({ $0.rect.minX > edge($0)! + 3 }).count * 10 >= second.count * 9 else { return body }
        guard let k = body.firstIndex(where: { l in number(l.text) == nil && edge(l).map { l.rect.minX <= $0 + 1.5 } == true && l.text.count > 4 }),
              body[..<k].contains(where: { number($0.text) != nil }) else { return body }
        return Array(body[..<k])
    }

    /// The labels of a numbered list in order, each one to three more than the one before (a year may open a line).
    static func sequence(_ body: [Line]) -> [Int] {
        var out: [Int] = []
        for l in body { if let n = number(l.text), out.isEmpty ? n == 1 : n > out.last! && n <= out.last! + 3 { out.append(n) } }
        return out
    }

    /// The first line after `last` opening with the number `n + 1`, a line opening with `n + 2` after it.
    private static func continuation(of n: Int, after last: Line, lines: (Int) -> [Line], pages: Int) -> Line? {
        var found: Line?
        for i in last.page..<pages {
            for l in lines(i) where i > last.page || (l.column, -l.rect.midY) > (last.column, -last.rect.midY) {
                guard let k = number(l.text) else { continue }
                if found == nil, k == n + 1 { found = l } else if found != nil, k == n + 2 { return found }
            }
            if let f = found, i > f.page { return nil }
        }
        return nil
    }

    /// The list ends at a heading after it: a short line set larger than the list, one opening an appendix, or a
    /// section's label and title set bold or in capitals ("A.1. Proof of Proposition 4.1", "A PROOF OF THEOREM 1"; a
    /// reference's line may open "A. Smith" in the list's weight), or a title in capitals set bold or centred
    /// ("ACKNOWLEDGMENTS"; PDFKit may not tell a face's weight).
    private static let section = try! NSRegularExpression(pattern: "^(?:[A-Z]|\\d{1,2})(?:\\.\\d{1,2})*(?:\\.\\s*|\\s+)\\p{Lu}\\p{L}")
    /// Most of a line's characters set in a bold face.
    static func bold(_ page: PDFPage, _ r: CGRect) -> Bool {
        guard let s = page.selection(for: r)?.attributedString, s.length > 0 else { return false }
        var heavy = 0
        s.enumerateAttribute(.font, in: NSRange(location: 0, length: s.length)) { v, range, _ in
            guard let f = v as? NSFont else { return }
            let name = f.fontName.lowercased()
            if CTFontGetSymbolicTraits(f as CTFont).contains(.traitBold) || name.contains("bold") || name.contains("cmbx") || name.contains("black") { heavy += range.length }
        }
        return heavy * 3 >= s.length * 2
    }

    private static func ended(_ body: [Line], _ doc: PDFDocument) -> [Line] {
        guard body.count > 4 else { return body }
        let sizes = body.prefix(40).compactMap { l in doc.page(at: l.page).map { LinkFinder.fontSize($0, l.rect) } }.filter { $0 > 0 }.sorted()
        let size = sizes.isEmpty ? 0 : sizes[sizes.count / 2]
        let appendix = try! NSRegularExpression(pattern: "^(?:[A-Z]\\.?\\s+)?(?:Appendix|APPENDIX|Appendices|APPENDICES|Supplementary|SUPPLEMENTARY|Supplemental|Checklist|CHECKLIST)\\b")
        var extent: [Int: (lo: CGFloat, hi: CGFloat)] = [:]
        for l in body { let k = l.page * 2 + l.column, e = extent[k]; extent[k] = (min(e?.lo ?? .infinity, l.rect.minX), max(e?.hi ?? -.infinity, l.rect.maxX)) }
        func centred(_ l: Line) -> Bool {
            guard let e = extent[l.page * 2 + l.column] else { return false }
            return l.rect.minX > e.lo + 20 && abs(l.rect.midX - (e.lo + e.hi) / 2) < 4
        }
        for (k, l) in body.enumerated() where k > 0 {
            if appendix.firstMatch(in: l.text, range: NSRange(location: 0, length: (l.text as NSString).length)) != nil && number(l.text) == nil { return Array(body[..<k]) }
            guard size > 0, l.text.count < 60, number(l.text) == nil, let p = doc.page(at: l.page) else { continue }
            if LinkFinder.fontSize(p, l.rect) > size * 1.15 { return Array(body[..<k]) }
            let capitals = l.text.filter(\.isLetter).count >= 6 && l.text.allSatisfy({ !$0.isLowercase })
            let numbered = section.firstMatch(in: l.text, range: NSRange(location: 0, length: (l.text as NSString).length)) != nil
            if numbered && (capitals || bold(p, l.rect)) || capitals && (centred(l) || bold(p, l.rect)) { return Array(body[..<k]) }
        }
        return body
    }

    /// A running head or foot, or a page's number: a page's first or last line, or one in its top or foot tenth, that
    /// is a number alone, or whose words, numbers left out, stand in the same place on a page two or one before or
    /// after (a head may alternate between odd and even pages; two entries may share a first line, so the PDF's text
    /// alone cannot tell).
    private static func furniture(_ doc: PDFDocument) -> (Line, PDFPage, [Line]) -> Bool {
        func key(_ t: some StringProtocol) -> String { LinkFinder.fold(String(t).filter { !$0.isNumber }) }
        func numbers(_ t: some StringProtocol) -> [Substring] { String(t).split { !$0.isNumber } }
        // a running head differs from its neighbours' in the page's number at most ("arXiv:1912.00578, 2019" under
        // "arXiv:2005.00341, 2020" on the next page is a reference)
        func same(_ a: some StringProtocol, _ b: some StringProtocol) -> Bool {
            let x = numbers(a), y = numbers(b)
            return key(a) == key(b) && x.count == y.count && zip(x, y).filter { $0 != $1 }.count <= 1
        }
        return { l, page, all in
            let box = page.bounds(for: .mediaBox)
            let top = all.map(\.rect.maxY).max() ?? box.maxY, foot = all.map(\.rect.minY).min() ?? box.minY
            guard l.rect.minY > box.maxY - box.height * 0.1 || l.rect.maxY < box.minY + box.height * 0.1
                    || l.rect.maxY >= top - 0.5 || l.rect.minY <= foot + 0.5 else { return false }
            let t = l.text.trimmingCharacters(in: .whitespaces)
            if t.allSatisfy({ $0.isNumber || " ivxlcIVXLC:–-".contains($0) }) { return true }
            let k = key(t)
            guard k.count >= 3 else { return false }
            let i = doc.index(for: page)
            return [-2, 2, -1, 1].contains { d in
                guard let other = doc.page(at: i + d), i + d >= 0 else { return false }
                return other.selection(for: l.rect.insetBy(dx: -2, dy: -1))?.string.map { same($0, t) } ?? false
            }
        }
    }

    /// The gutter of a page holding two columns: near the middle, the widest run that the fewest lines of letters and
    /// digits cross, a fifth of them at most (a title, a caption, a table or an appendix set across the page cross it
    /// and are read whole), with a fifth of the text each side; on a page of eight lines or more, a run crossed by a
    /// line more than the fewest still counts (one in fifty). Counted by lines crossing, not by lines leaving it open:
    /// the two columns' lines need not stand at one height. Its middle splits the columns, so a column of labels set
    /// right-aligned before the text is the right column's.
    static func layout(_ t: CiteFinder.PageText, _ page: PDFPage) -> Layout {
        let box = page.bounds(for: .mediaBox)
        let cs = upright(t.chars).filter { ($0.c.isLetter || $0.c.isNumber) && $0.rect.maxY < box.maxY - box.height * 0.06 && $0.rect.minY > box.minY + box.height * 0.05 }
        let rows = Self.rows(cs, t.height).map { $0.map(\.rect).sorted { $0.minX < $1.minX } }
        guard rows.count >= 3 else { return Layout(split: nil) }
        let xs = stride(from: Int(box.minX + box.width * 0.3), through: Int(box.minX + box.width * 0.7), by: 1).map { CGFloat($0) }
        let crossing = xs.map { x in rows.reduce(0) { n, r in n + (Self.crosses(r, x) ? 1 : 0) } }
        guard let fewest = crossing.min(), fewest * 5 <= rows.count else { return Layout(split: nil) }
        var best: (lo: CGFloat, hi: CGFloat)?, run: CGFloat?
        for (k, x) in xs.enumerated() {
            if crossing[k] <= fewest + (rows.count >= 8 ? max(1, rows.count / 50) : 0) {
                if run == nil { run = x }
                if let r = run, x - r > (best.map { $0.hi - $0.lo } ?? -1) { best = (r, x) }
            } else { run = nil }
        }
        guard let g = best else { return Layout(split: nil) }
        let x = (g.lo + g.hi) / 2
        let left = cs.filter { $0.rect.maxX <= x }.count, right = cs.filter { $0.rect.minX >= x }.count
        return left * 5 >= cs.count && right * 5 >= cs.count ? Layout(split: x) : Layout(split: nil)
    }

    /// The characters set across the page: three or more following each other in the PDF's text, each right above or
    /// below the one before, are set sideways (a publisher's stamp down the margin; a label "2." under "1." is two).
    static func upright(_ cs: [(rect: CGRect, c: Character)]) -> [(rect: CGRect, c: Character)] {
        guard cs.count > 2 else { return cs }
        func stacked(_ a: CGRect, _ b: CGRect) -> Bool { abs(a.midX - b.midX) < a.width / 2 && abs(a.midY - b.midY) > a.height / 2 }
        let pair = (0..<cs.count - 1).map { stacked(cs[$0].rect, cs[$0 + 1].rect) }
        func run(_ k: Int) -> Bool { k >= 0 && k + 1 < pair.count && pair[k] && pair[k + 1] }
        return cs.indices.filter { k in !(run(k) || run(k - 1) || run(k - 2)) }.map { cs[$0] }
    }

    /// Whether a line runs across a place: a character on it, or a word's space under 8 points around it.
    static func crosses(_ r: [CGRect], _ x: CGFloat) -> Bool {
        guard let k = r.firstIndex(where: { $0.maxX > x }) else { return false }
        return r[k].minX < x || k > 0 && r[k].minX - r[k - 1].maxX < 8
    }

    /// Characters within 0.45 of a line's height of each other's middles: PDFKit's boxes are the line's own height, so
    /// a superscript stays in its line.
    static func rows(_ cs: [(rect: CGRect, c: Character)], _ h: CGFloat) -> [[(rect: CGRect, c: Character)]] {
        var groups: [[(rect: CGRect, c: Character)]] = [], mid = CGFloat.infinity
        for ch in cs.sorted(by: { $0.rect.midY > $1.rect.midY }) {
            if !groups.isEmpty, mid - ch.rect.midY < 0.45 * h { groups[groups.count - 1].append(ch) } else { groups.append([ch]); mid = ch.rect.midY }
        }
        return groups
    }

    /// A page's lines in reading order: each column's from the top, the left column's first.
    static func lines(_ t: CiteFinder.PageText, _ page: PDFPage, _ i: Int, _ layout: Layout) -> [Line] {
        var out: [Line] = []
        for row in rows(upright(t.chars), t.height) {
            var sides: [Int: [(rect: CGRect, c: Character)]] = [:]
            // a line running on over the gutter (a heading set across the page) stays whole, in the first column
            let across = layout.split.map { x in
                let r = row.sorted { $0.rect.minX < $1.rect.minX }
                return zip(r, r.dropFirst()).contains { $0.rect.midX < x && $1.rect.midX >= x && $1.rect.minX - $0.rect.maxX < t.height * 0.8 }
            } ?? true
            for ch in row { sides[across ? 0 : layout.column(ch.rect.midX), default: []].append(ch) }
            for (c, chars) in sides {
                let sorted = chars.sorted { $0.rect.minX < $1.rect.minX }
                var s = "", r = CGRect.null
                for (k, ch) in sorted.enumerated() {
                    if k > 0, ch.rect.minX - sorted[k - 1].rect.maxX > 0.12 * t.height { s += " " }
                    s.append(ch.c); r = r.union(ch.rect)
                }
                out.append(Line(page: i, column: c, rect: r, text: s, across: across && layout.split != nil))
            }
        }
        return out.sorted { ($0.column, -$0.rect.midY) < ($1.column, -$1.rect.midY) }
    }

    static func endsSentence(_ t: String) -> Bool { t.hasSuffix(".") || t.hasSuffix(".)") || t.hasSuffix("]") }
    /// An entry opening with its first author: surname first ("Aho, A. V.;", ICML's "Bengio, Yoshua,"), or initials
    /// first ("G. Aglin,").
    static func opensEntry(_ t: String) -> Bool {
        let r = NSRange(location: 0, length: (t as NSString).length)
        return forms.contains { $0.1.firstMatch(in: t, range: r) != nil }
    }
    static let particle = "(?:(?:van|von|de|der|den|di|du|da|del|la|le)\\s+)*"
    static let forms: [(Form, NSRegularExpression)] = [
        (.label, keyLabel),
        (.surname, try! NSRegularExpression(pattern: "^\\s*" + particle + "\\p{Lu}[\\p{L}\\u00A8\\u00B4'’ -]{0,40}?,\\s|^\\s*\\p{Lu}[\\p{L}&' -]{0,40}?\\.\\s+(?:19|20)\\d{2}")),
        (.initials, try! NSRegularExpression(pattern: "^\\s*(?:\\p{Lu}\\.[\\s-]*)+" + particle + "\\p{Lu}[\\p{L}\\u00A8\\u00B4'’-]+(?:,|\\.|\\s+and\\s)")),
    ]

    /// An entry's key, from how it opens (a numbered entry's label left out).
    static func key(_ text: String, numbered: Bool) -> Key? {
        var t = text
        if let r = t.range(of: "^\\s*(?:\\[\\d{1,4}\\]|\\(\\d{1,4}\\)|\\d{1,4}\\.)\\s*", options: .regularExpression) { t.removeSubrange(r) }
        let range = NSRange(location: 0, length: (t as NSString).length)
        let form = forms.first { $0.1.firstMatch(in: t, range: range) != nil }?.0 ?? (numbered ? .initials : .surname)
        // a list of authors ends at its year (AAAI's) or at a word ending a sentence ("Courville, Aaron.")
        let listEnd = t.range(of: "\\p{L}{2,}\\.(?:\\s|$)", options: .regularExpression)?.upperBound ?? t.endIndex
        let year = t.range(of: "(?:19|20)\\d{2}", options: .regularExpression)?.lowerBound ?? t.endIndex
        let first: String, count: Int, authors: String
        switch form {
        case .surname:
            first = String(t.prefix(while: { $0 != "," && $0 != "." }))
            authors = String(t[..<min(year, listEnd)])
            // AAAI's "Aho, A. V.; Garey, M. R.; and Ullman, J. D."; ICML's names in pairs, "Bengio, Yoshua, Goodfellow, Ian J, and Courville, Aaron"
            count = authors.contains(";") ? authors.split(separator: ";").count : max(1, LinkFinder.names(authors).count / 2)
        case .initials:
            let rest = t.replacingOccurrences(of: "^\\s*(?:\\p{Lu}\\.[\\s-]*)+", with: "", options: .regularExpression)
            first = rest.components(separatedBy: " and ")[0].prefix(while: { $0 != "," && $0 != "." }).description
            authors = String(t[..<listEnd])
            count = LinkFinder.names(authors).count
        case .label:
            let label = String(t.drop(while: { $0 != "[" }).dropFirst().prefix(while: { $0 != "]" }))
            first = label.components(separatedBy: " et al")[0].components(separatedBy: " and ")[0].components(separatedBy: " & ")[0].prefix(while: { $0 != "," }).description
            authors = String(t[..<listEnd])
            count = label.contains("et al") ? 3 : label.contains(" and ") || label.contains("&") ? 2 : 1
        }
        return Key(surname: first.trimmingCharacters(in: .whitespaces), count: count, authors: authors, form: form)
    }

    /// Each line takes the pitch around its middle: its characters' box may be taller than the pitch (Nature's lines
    /// set close) or shorter than its capitals (radford's 8 points on a 12-point pitch), and entries so cut tile the
    /// column.
    static func pad(_ ls: [Line], _ pitch: CGFloat) -> CGRect {
        let r = ls.reduce(CGRect.null) { $0.union($1.rect) }
        let top = ls.map(\.rect.midY).max()! + pitch / 2, foot = ls.map(\.rect.midY).min()! - pitch / 2
        return CGRect(x: r.minX - 6, y: foot, width: r.width + 12, height: top - foot)
    }
}
