// every citation in the text grouped under the reference it finds, read a page at a time so that a card asked meanwhile
// waits on one page at most; and what a reference's card shows of each citation: its lines, and the line above and
// below
import PDFKit

extension CiteSearch {
    public struct Citation: Equatable { public let page: Int; public let lines: [CGRect] }
    public struct Cited {
        public let entry: CiteFinder.Entry
        /// In reading order: by page, then a page's left column before its right, then down.
        public internal(set) var citations: [Citation]
    }

    /// Whether every page has been read.
    public var citationsRead: Bool { citedRead.count == doc.pageCount }

    /// A page's citations, the PDF's own links and the mentions with none, each under the reference it finds.
    public func readCitations(onPage i: Int) {
        guard !citedRead.contains(i), let page = doc.page(at: i) else { return }
        citedRead.insert(i)
        guard let list = index.list else { return }
        func add(_ f: Found?, _ lines: [CGRect]) {
            // a reference has no page label; a figure's or a section's has
            guard let f, f.page == nil, let first = f.entry.pieces.first, !lines.isEmpty else { return }
            let p = doc.index(for: first.page)
            let key = "\(p) \(Int(first.rect.minX)) \(Int(first.rect.minY))"
            let k: Int
            if let known = citedKeys[key] { k = known } else { cited.append(Cited(entry: f.entry, citations: [])); k = cited.count - 1; citedKeys[key] = k }
            var c = Citation(page: i, lines: lines)
            guard !cited[k].citations.contains(c) else { return }
            // one citation in two links ("Brown et al. (2020)", the names and the year each a link of their own)
            if let j = cited[k].citations.firstIndex(where: { $0.page == i && Self.adjoin($0.lines, c.lines, on: page) }) {
                c = Citation(page: i, lines: (cited[k].citations[j].lines + c.lines).sorted { ($0.minY > $1.minY + 2) || (abs($0.minY - $1.minY) <= 2 && $0.minX < $1.minX) })
                cited[k].citations.remove(at: j)
            }
            cited[k].citations.append(c)
            let mid = page.bounds(for: .mediaBox).midX
            func column(_ c: Citation) -> Int { c.lines[0].midX < mid ? 0 : 1 }
            cited[k].citations.sort { a, b in (a.page, column(a), -a.lines[0].maxY) < (b.page, column(b), -b.lines[0].maxY) }
        }
        var seen: [CGRect] = []
        let links = page.annotations.filter { $0.type == "Link" && LinkFinder.target(of: $0) != nil }
        for a in links {
            let around = LinkFinder.mention(around: a, on: page)
            let link = around?.link ?? a
            guard !seen.contains(link.bounds) else { continue }
            seen.append(link.bounds)
            add(find(.link(page: i, bounds: link.bounds)), around.map { LinkFinder.span(of: $0.mention, on: page) } ?? [a.bounds])
        }
        // a list's own labels and names are no citations
        for m in index.mentions(on: i) where (m.isCited || m.kind == .citation) && !list.holds(page: i, m.rect) {
            // one on a link is that link's, read above, though the link be another's too (a table's rows set close)
            let lines = m.lines.isEmpty ? [m.rect] : m.lines
            guard !links.contains(where: { a in lines.contains { $0.intersects(a.bounds) } }) else { continue }
            if m.isCited { add(find(.mention(page: i, m)), lines); continue }
            for n in index.numbers(of: m) ?? [] { add(find(.mention(page: i, m.citing(n))), lines) }
        }
    }

    /// Whether one span of lines ends where the other starts, on one line with nothing but spaces and punctuation between.
    static func adjoin(_ a: [CGRect], _ b: [CGRect], on page: PDFPage) -> Bool {
        func next(_ x: CGRect, _ y: CGRect) -> Bool {
            guard abs(x.midY - y.midY) < min(x.height, y.height) / 2, y.minX > x.minX else { return false }
            guard y.minX > x.maxX else { return true }
            let gap = CGRect(x: x.maxX, y: min(x.minY, y.minY), width: y.minX - x.maxX, height: max(x.height, y.height))
            return !(page.selection(for: gap)?.string ?? "").contains { $0.isLetter || $0.isNumber }
        }
        guard let al = a.last, let af = a.first, let bl = b.last, let bf = b.first else { return false }
        return next(al, bf) || next(bl, af)
    }

    /// A citation's lines as its card shows them: the lines it stands on, with the line above and the line below.
    public func shown(_ c: Citation) -> CGRect {
        guard let page = doc.page(at: c.page) else { return c.lines[0] }
        return Self.shown(c.lines, on: page)
    }
    /// Lines on a page as a card shows them: with the line above and the line below.
    public static func shown(_ lines: [CGRect], on page: PDFPage) -> CGRect {
        var box = CGRect.null, h: CGFloat = 0
        for r in lines {
            guard let l = page.selectionForLine(at: CGPoint(x: r.midX, y: r.midY)) else { continue }
            let b = l.bounds(for: page); box = box.union(b); h = max(h, b.height)
        }
        guard !box.isNull else { return lines.dropFirst().reduce(lines[0]) { $0.union($1) } }
        let x = lines[0].midX
        for y in [box.maxY + h * 0.8, box.minY - h * 0.8] {
            guard let l = page.selectionForLine(at: CGPoint(x: x, y: y)) else { continue }
            let b = l.bounds(for: page)
            // a line of the text, not a figure's or a heading's block
            if b.height < h * 2.5, y > box.maxY ? b.minY >= box.maxY - h * 0.5 : b.maxY <= box.minY + h * 0.5 { box = box.union(b) }
        }
        return box
    }
}
