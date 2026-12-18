// the bibliography entry a citation link points at: hyperref links a citation to an anchor at its \bibitem. Lines are
// built from the characters' boxes, as PDFKit's line pieces come out of order in ACM papers and split a justified line
// at a wide space. ACM's labels are right-aligned, APA's anchors stand 5 points above their entry, and NeurIPS's and
// ICML's entries do not hang. PDFKit only: a command-line survey runs this same file.
import PDFKit

public enum CiteFinder {
    struct Line { var rect: CGRect; var text: String }
    /// `text` for the trial; `mark` a point to dot on the first piece's page.
    public struct Entry {
        public var pieces: [(page: PDFPage, rect: CGRect)]; public var text: String; public var mark: CGPoint? = nil
        public init(pieces: [(page: PDFPage, rect: CGRect)], text: String, mark: CGPoint? = nil) { self.pieces = pieces; self.text = text; self.mark = mark }
    }

    /// A numbered entry's text up to another entry's label: where PDFKit's text is not where it is drawn or a line is
    /// read across both columns, the lines taken run on into the next entries, whose titles would be found instead.
    public static func alone(_ text: String) -> String {
        guard let own = text.range(of: "^\\[[0-9]{1,4}\\]", options: .regularExpression),
              let next = text.range(of: "\\s\\[[0-9]{1,4}\\]\\s", options: .regularExpression, range: own.upperBound..<text.endIndex) else { return text }
        return String(text[..<next.lowerBound])
    }

    /// An entry's lines as one text. A hyphen ending a line between two letters becomes a soft hyphen (U+00AD) with no
    /// space: a compound's own hyphen ("Model-agnostic") cannot be told from a word's broken there ("expla-nations"),
    /// and the lookup tries both (Lookup.searchable). An en dash ending a line (a page range) takes no space either.
    public static func joined<S: StringProtocol>(_ lines: [S]) -> String {
        var out = ""
        for line in lines {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty else { continue }
            if let last = out.last, "-\u{2010}\u{AD}".contains(last), out.dropLast().last?.isLetter == true, t.first?.isLetter == true {
                out = String(out.dropLast()) + "\u{AD}" + t
            } else if out.last == "\u{2013}" || out.isEmpty { out += t }
            else { out += " " + t }
        }
        return out
    }

    public final class Anchors {
        private var byPage: [ObjectIdentifier: [CGPoint]] = [:]
        /// natbib's \citet links the names apart from the year ("Liu et al. (2018)"): either is a citation when any
        /// link to the same anchor is.
        private var toAnchor: [String: [(PDFAnnotation, PDFPage)]] = [:]
        public init(_ doc: PDFDocument) {
            for i in 0..<doc.pageCount {
                guard let page = doc.page(at: i) else { continue }
                for a in page.annotations where a.type == "Link" {
                    guard let d = CiteFinder.destination(a), let to = d.page else { continue }
                    byPage[ObjectIdentifier(to), default: []].append(d.point)
                    toAnchor[Anchors.key(d), default: []].append((a, page))
                }
            }
        }
        func on(_ page: PDFPage) -> [CGPoint] { byPage[ObjectIdentifier(page)] ?? [] }
        private static func key(_ d: PDFDestination) -> String { "\(ObjectIdentifier(d.page!).hashValue) \(d.point.x) \(d.point.y)" }
        func isCitation(_ a: PDFAnnotation, on page: PDFPage) -> Bool {
            if CiteFinder.isCitation(a, on: page) { return true }
            guard let d = CiteFinder.destination(a) else { return false }
            return (toAnchor[Anchors.key(d)] ?? []).contains { o, p in o !== a && CiteFinder.isCitation(o, on: p) }
        }
    }

    /// Nil for a link to a whole page: no point, nothing to cut.
    public static func destination(_ a: PDFAnnotation) -> PDFDestination? {
        guard let d = a.destination ?? (a.action as? PDFActionGoTo)?.destination, d.page != nil,
              d.point.y < 100_000, d.point.x < 100_000 else { return nil }   // kPDFDestinationUnspecifiedValue is FLT_MAX
        return d
    }

    /// A page's characters with their boxes, each from a one-character selection (4 ms a page): PDFKit's
    /// characterBounds(at:) counts characters otherwise than the page's string, its boxes drifting a line and more down
    /// a page. The boxes are the line's height; their median height is the page's line.
    public final class PageText {
        public let chars: [(rect: CGRect, c: Character)]
        let height: CGFloat
        public init(_ page: PDFPage) {
            let s = (page.string ?? "") as NSString
            var out: [(CGRect, Character)] = []
            out.reserveCapacity(s.length)
            for i in 0..<s.length {
                guard let u = UnicodeScalar(s.character(at: i)), !Character(u).isWhitespace,
                      let r = page.selection(for: NSRange(location: i, length: 1))?.bounds(for: page), r.width > 0.1, r.height > 0.1 else { continue }
                out.append((r, Character(u)))
            }
            chars = out
            let hs = out.map(\.0.height).sorted()
            height = hs.isEmpty ? 12 : hs[hs.count / 2]
        }
    }

    /// Characters join a line within 0.45 of a line's height: PDFKit's boxes are the line's own height, so a
    /// superscript stays in its line. `keepFrom`: the end of a line of the column beside.
    static func lines(_ text: PageText, in rect: CGRect, keepFrom: CGFloat, keepLabels: Bool = false) -> [Line] {
        let h = text.height
        let inside = text.chars.filter { rect.contains(CGPoint(x: $0.rect.midX, y: $0.rect.midY)) }.sorted { $0.rect.midY > $1.rect.midY }
        var groups: [[(rect: CGRect, c: Character)]] = []
        var mid: CGFloat = .infinity
        for ch in inside {
            if !groups.isEmpty, mid - ch.rect.midY < 0.45 * h { groups[groups.count - 1].append(ch) }
            else { groups.append([ch]); mid = ch.rect.midY }
        }
        var out: [Line] = []
        for g in groups {
            let row = g.sorted { $0.rect.minX < $1.rect.minX }
            // a short run ending before `keepFrom` is the column beside's (a hyphen at its line's end)
            var runs: [[(rect: CGRect, c: Character)]] = [[row[0]]]
            for ch in row.dropFirst() {
                if ch.rect.minX - runs[runs.count - 1].last!.rect.maxX > 0.8 * h { runs.append([ch]) } else { runs[runs.count - 1].append(ch) }
            }
            // with `keepLabels`, a heading's number set apart from its title stays ("2 Framework")
            let kept = runs.filter { run in !(run.last!.rect.maxX < keepFrom && run.count <= 3 && !(keepLabels && run.contains { $0.c.isLetter || $0.c.isNumber })) }.flatMap { $0 }
            guard !kept.isEmpty else { continue }
            var r = CGRect.null, s = ""
            for (i, ch) in kept.enumerated() {
                if i > 0, ch.rect.minX - kept[i - 1].rect.maxX > 0.12 * h { s += " " }
                s.append(ch.c); r = r.union(ch.rect)
            }
            out.append(Line(rect: r, text: s))
        }
        return out
    }

    /// `pitch`: the lower quartile of the gaps between lines, so the space between entries and before headings does not
    /// count.
    struct Column {
        let lines: [Line]
        let pitch: CGFloat
        init(_ text: PageText, page: PDFPage, x: CGFloat, right: CGFloat) {
            let box = page.bounds(for: .mediaBox)
            lines = CiteFinder.lines(text, in: CGRect(x: x - 2, y: box.minY, width: right - x + 2, height: box.height), keepFrom: x + 12)
                .filter { $0.rect.maxX > x + 12 && $0.rect.minX < right - 12 }
            let gaps = zip(lines, lines.dropFirst()).map { $0.rect.midY - $1.rect.midY }.filter { $0 > 2 }.sorted()
            pitch = gaps.isEmpty ? 12 : gaps[gaps.count / 4]
        }
        func first(under y: CGFloat) -> Int? {
            let near = lines.indices.filter { lines[$0].rect.maxY <= y + 3 && lines[$0].rect.maxY >= y - 2 * pitch }
            guard let minX = near.map({ lines[$0].rect.minX }).min() else { return nil }
            return near.filter { lines[$0].rect.minX <= minX + 2 }.min { abs(lines[$0].rect.maxY - y) < abs(lines[$1].rect.maxY - y) }
        }
        /// `ranOut`: the column ended first.
        func take(from i: Int, until floor: CGFloat) -> (lines: [Line], ranOut: Bool) {
            var out = [lines[i]], hang: CGFloat?
            var j = i + 1
            while j < lines.count {
                let l = lines[j]
                if l.rect.midY < floor || lines[j - 1].rect.midY - l.rect.midY > pitch * 1.3 { return (out, false) }
                if out.count == 1, l.rect.minX > out[0].rect.minX + 3 { hang = l.rect.minX }
                if let hang, l.rect.minX < hang - 2 { return (out, false) }
                out.append(l); j += 1
            }
            return (out, true)
        }
    }

    /// A superscript is told by its size: PDFKit keeps the sizes, though it names every font Helvetica.
    public static func isCitation(_ a: PDFAnnotation, on page: PDFPage) -> Bool {
        if isCitationAlone(a, on: page) { return true }
        // natbib's author and year are two links to one anchor, the year at times on the next line
        guard let d = destination(a) else { return false }
        let links = page.annotations.filter { $0.type == "Link" }
        guard let i = links.firstIndex(where: { $0 === a }) else { return false }
        return [i - 1, i + 1].contains { j in
            links.indices.contains(j) && destination(links[j]).map { $0.page == d.page && $0.point == d.point } == true && isCitationAlone(links[j], on: page)
        }
    }
    private static func isCitationAlone(_ a: PDFAnnotation, on page: PDFPage) -> Bool {
        let b = a.bounds
        guard let sel = page.selection(for: b), let s = sel.string?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return false }
        if s.range(of: "(19|20)\\d\\d", options: .regularExpression) != nil { return true }
        guard s.allSatisfy({ $0.isNumber || ",-–".contains($0) }) else { return false }
        let wider = page.selection(for: b.insetBy(dx: -8, dy: 0))?.string ?? ""
        if wider.contains("[") || wider.contains("]") { return true }
        func largest(_ sel: PDFSelection?) -> CGFloat {
            guard let t = sel?.attributedString, t.length > 0 else { return 0 }
            var m: CGFloat = 0
            t.enumerateAttribute(.font, in: NSRange(location: 0, length: t.length)) { v, _, _ in m = max(m, (v as? NSFont)?.pointSize ?? 0) }
            return m
        }
        // a raised number linking to its own page is a footnote's mark, not a citation
        guard destination(a)?.page != page else { return false }
        let own = largest(sel), beside = largest(page.selection(for: b.insetBy(dx: -40, dy: 0)))
        return own > 0 && own < 0.8 * beside
    }

    /// `force`: a link LinkFinder found landing on a bibliography's entry, which the citation test did not know.
    public static func entry(for a: PDFAnnotation, on linkPage: PDFPage, in doc: PDFDocument, anchors: Anchors, force: Bool = false, text: (PDFPage) -> PageText) -> Entry? {
        guard let d = destination(a), let page = d.page, force || anchors.isCitation(a, on: linkPage) else { return nil }
        let x = d.point.x, y = d.point.y
        let here = anchors.on(page)
        let box = page.bounds(for: .mediaBox)
        let next = here.filter { abs($0.x - x) < 20 && $0.y < y - 2 }.map(\.y).max()
        let right = rightEdge(of: x, here, text(page), box)
        let c = Column(text(page), page: page, x: x, right: right)
        guard let i = c.first(under: y) else { return nil }
        let stop = next.flatMap { c.first(under: $0) }.map { c.lines[$0].rect.midY + 1 } ?? box.minY
        let (taken, ranOut) = c.take(from: i, until: stop)
        var pieces = [(page: page, rect: pad(taken, c.pitch))]
        var words = taken.map(\.text)
        // run off the column's foot: the rest just above the next column's first entry, at its pitch and indent
        if ranOut {
            var np = page, nx = here.map(\.x).filter { $0 > x + 100 }.min()
            if nx == nil, doc.index(for: page) + 1 < doc.pageCount, let p = doc.page(at: doc.index(for: page) + 1) { np = p; nx = anchors.on(p).map(\.x).min() }
            if let nx {
                let there = anchors.on(np), nbox = np.bounds(for: .mediaBox)
                let nright = rightEdge(of: nx, there, text(np), nbox)
                let nc = Column(text(np), page: np, x: nx, right: nright)
                let hang = taken.count > 1 && taken[1].rect.minX > taken[0].rect.minX + 3 ? taken[1].rect.minX - taken[0].rect.minX : nil
                if let top = there.filter({ abs($0.x - nx) < 20 }).map(\.y).max(), let f = nc.first(under: top), f > 0 {
                    let edge = nc.lines[f].rect.minX
                    var k = f - 1, run: [Line] = []
                    while k >= 0 {
                        let l = nc.lines[k], below = nc.lines[k + 1]
                        // the first step up crosses the space between two entries, which may be wider than a line
                        if l.rect.midY - below.rect.midY > nc.pitch * (k == f - 1 ? 2.2 : 1.3) { break }
                        if abs(l.rect.minX - (edge + (hang ?? 0))) > 2 { break }
                        run.insert(l, at: 0); k -= 1
                    }
                    if !run.isEmpty {
                        // from the column's edge, so its lines stay indented under the first piece's
                        var r = pad(run, nc.pitch); let w = r.maxX; r.origin.x = min(r.minX, edge - 6); r.size.width = w - r.minX
                        pieces.append((page: np, rect: r)); words += run.map(\.text)
                    }
                }
            }
        }
        return Entry(pieces: pieces, text: alone(joined(words)))
    }

    /// A line's box is its selection's, taller than the pitch where lines are set close (Nature's references): half the
    /// overlap comes off top and bottom.
    private static func pad(_ ls: [Line], _ pitch: CGFloat) -> CGRect {
        let heights = ls.map(\.rect.height).sorted()
        let overlap = max(0, heights[heights.count / 2] - pitch)
        return ls.reduce(CGRect.null) { $0.union($1.rect) }.insetBy(dx: -6, dy: overlap / 2)
    }
    /// 2 short of where the next column's entries begin, read from their text: an anchor may stand on its entry's label
    /// (Nature's) or well left of it (natbib's).
    private static func rightEdge(of x: CGFloat, _ anchors: [CGPoint], _ text: PageText, _ box: CGRect) -> CGFloat {
        guard let nx = anchors.map(\.x).filter({ $0 > x + 100 }).min() else { return box.maxX - 30 }
        let starts = anchors.filter { abs($0.x - nx) < 20 }.compactMap { a in
            text.chars.filter { $0.rect.minX >= nx - 2 && $0.rect.minX < nx + 60 && $0.rect.maxY <= a.y + 3 && $0.rect.maxY >= a.y - 24 }.map(\.rect.minX).min() }
        return (starts.min() ?? nx + 10) - 2
    }
}
