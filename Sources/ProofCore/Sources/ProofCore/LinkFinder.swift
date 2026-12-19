// what a link that is not a citation points at, cut from the page by its kind. Floats are found as PDFFigures 2.0 finds
// them (Clark and Divvala, 2016), the window kept as Skim keeps its preview, mentions with no link read as Zotero and
// Sioyek read them. PDFKit only.
import PDFKit

public enum LinkFinder {
    public enum Kind: String { case equation, float, footnote, statement, section, window }

    /// `point` nil for a link to a whole page (/Fit), which has none; a destination naming a top and no left stands at
    /// the page's left edge.
    public static func target(of a: PDFAnnotation) -> (page: PDFPage, point: CGPoint?)? {
        guard let d = destination(of: a) else { return nil }
        return (d.page, d.top.map { CGPoint(x: d.left ?? d.page.bounds(for: .mediaBox).minX, y: $0) })
    }

    public static func cut(for a: PDFAnnotation, on linkPage: PDFPage, text: (PDFPage) -> CiteFinder.PageText,
                    ink: ((PDFPage, CiteFinder.PageText) -> InkMap)? = nil) -> (kind: Kind, entry: CiteFinder.Entry)? {
        guard let target = Self.target(of: a) else { return nil }
        let label = Self.label(of: linkPage.selection(for: a.bounds)?.string ?? "")
        return cut(to: target.page, at: target.point, label: label, onLinkPage: target.page == linkPage,
                   body: fontSize(linkPage, a.bounds.insetBy(dx: -60, dy: 0)), text: text, ink: ink)
    }

    /// `onLinkPage`: the link stands on the same page (a footnote's); `body`: the type size around the link, 0 when
    /// unknown; `given` nil: the top of the page's text.
    public static func cut(to page: PDFPage, at given: CGPoint?, label: String, onLinkPage: Bool, body: CGFloat,
                    text: (PDFPage) -> CiteFinder.PageText, ink: ((PDFPage, CiteFinder.PageText) -> InkMap)? = nil) -> (kind: Kind, entry: CiteFinder.Entry)? {
        let t = text(page)
        guard !t.chars.isEmpty else { return nil }
        let box = page.bounds(for: .mediaBox)
        let textTop = t.chars.map(\.rect.maxY).filter { $0 < box.maxY - box.height * 0.08 }.max() ?? box.maxY - box.height * 0.08
        let d = (point: given ?? CGPoint(x: t.chars.map(\.rect.minX).min() ?? box.minX, y: textTop + 2), page: page)
        let y = d.point.y
        let cols = Columns(t, box)
        let (colX, colR) = cols.column(at: d.point.x)
        let col = Self.lines(t, box, colX, colR)
        guard !col.isEmpty else { return nil }
        // never under a body line's: on a page of figures or of a small table the column's "lines" are tick labels and
        // table cells a few points apart
        let pitch = max(Self.pitch(col), t.height * 1.15)
        // where its full lines begin: a margin's note or an arXiv stamp may stand further out
        let fullStarts = col.filter { $0.rect.width > (colR - colX) * 0.6 }.map(\.rect.minX).sorted()
        let edge = fullStarts.isEmpty ? colX : fullStarts[fullStarts.count / 2]
        let overlap = max(0, (col.map(\.rect.height).sorted()[col.count / 2]) - pitch)
        func entry(_ kind: Kind, _ r: CGRect, mark: CGPoint? = nil) -> (kind: Kind, entry: CiteFinder.Entry) {
            let padded = (kind == .window ? r.insetBy(dx: -6, dy: -4) : r.insetBy(dx: -6, dy: overlap / 2 - 2)).intersection(box)
            let words = CiteFinder.joined((page.selection(for: padded)?.string ?? "").split(whereSeparator: \.isNewline))
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return (kind, CiteFinder.Entry(pieces: [(page: page, rect: padded)], text: words, mark: mark))
        }
        // the window kept inside the column's text, as Skim keeps its preview
        let body0 = col.filter { $0.rect.minY < box.maxY - box.height * 0.08 }
        let colTop = body0.map(\.rect.maxY).max() ?? y + pitch, colBottom = col.map(\.rect.minY).min() ?? y - 150
        let tall = 150 + pitch
        var wTop = min(y + pitch, colTop + 2), wBottom = wTop - tall
        if wBottom < colBottom - 2 { wBottom = colBottom - 2; wTop = min(colTop + 2, wBottom + tall) }
        let window = entry(.window, CGRect(x: colX, y: wBottom, width: colR - colX, height: max(pitch, wTop - wBottom)), mark: given)
        func atLine(_ i: Int) -> (kind: Kind, entry: CiteFinder.Entry)? {
            let first = squeezed(col[i].text), small = body > 0 && fontSize(page, col[i].rect) < body * 0.92

            if onLinkPage, y < box.minY + box.height * 0.35, small, first.hasPrefix(squeezed(label)) {
                var r = col[i].rect
                for j in (i + 1)..<min(col.count, i + 16) {
                    if col[j - 1].rect.midY - col[j].rect.midY > pitch * 1.35 { break }
                    r = r.union(col[j].rect)
                }
                return entry(.footnote, CGRect(x: colX, y: r.minY, width: colR - colX, height: r.height))
            }

            if statements.contains(where: { opens(first, $0, label) }) {
                // 2.6 lines next to a display, whose space and raised marks are the statement's own; 2.6 throughout ran
                // on into the next paragraph in four statements of eight
                let w = colR - colX
                func display(_ l: CiteFinder.Line) -> Bool { l.rect.minX > edge + w * 0.09 || (l.rect.minX > edge + w * 0.03 && l.rect.width < w * 0.8) }
                var r = col[i].rect
                for j in (i + 1)..<min(col.count, i + 16) {
                    let before = col[j - 1], l = col[j], g = before.rect.midY - l.rect.midY
                    let limit = display(before) || display(l) ? pitch * 2.6 : pitch * 1.35
                    let paragraph = !display(before) && !display(l) && before.rect.maxX < colR - w * 0.1
                        && l.rect.minX > edge + 4 && l.rect.minX < edge + w * 0.08
                    if squeezed(l.text).hasPrefix("Proof") || g > limit || paragraph { break }
                    r = r.union(l.rect)
                }
                return entry(.statement, CGRect(x: colX, y: r.minY, width: colR - colX, height: r.height))
            }

            if !small, isHeading(col[i].text, label) {
                var r = col[i].rect
                for j in (i + 1)..<min(col.count, i + 7) {
                    if j > i + 1, col[j - 1].rect.midY - col[j].rect.midY > pitch * 1.3 { break }
                    r = r.union(col[j].rect)
                }
                return entry(.section, CGRect(x: colX, y: r.minY, width: colR - colX, height: r.height))
            }

            return nil
        }

        guard !label.isEmpty else { return window }
        // the line at the target first, so a heading's number is never taken for a figure's further down
        if let i = col.firstIndex(where: { $0.rect.maxY <= y + 4 }) {
            if let found = atLine(i) { return found }
            // the anchor may stand a few lines above what it names; never past the equation it names, nor from a
            // float's caption (an algorithm's numbered lines, "1 ℓ ← …", read as a heading)
            var k = i + 1
            let caption = captions.contains { opens(squeezed(col[i].text), $0, label) }
            while !caption, k < col.count, k <= i + 4, y - col[k].rect.maxY < pitch * 5, !squeezed(col[k - 1].text).hasSuffix("(\(label))") {
                if let found = atLine(k) { return found }
                k += 1
            }
        }

        if let k = col.firstIndex(where: { squeezed($0.text).hasSuffix("(\(label))") && abs($0.rect.midY - y) < 60 }) {
            var top = k, bottom = k
            while top > 0, col[top - 1].rect.midY - col[top].rect.midY < pitch * 1.6, col[top - 1].rect.minX > edge + 15 { top -= 1 }
            while bottom + 1 < col.count, col[bottom].rect.midY - col[bottom + 1].rect.midY < pitch * 1.6, col[bottom + 1].rect.minX > edge + 15,
                  !squeezed(col[bottom + 1].text).hasSuffix(")") || squeezed(col[bottom + 1].text).hasSuffix("(\(label))") { bottom += 1 }
            let r = col[top...bottom].reduce(CGRect.null) { $0.union($1.rect) }
            return entry(.equation, CGRect(x: colX, y: r.minY, width: colR - colX, height: r.height))
        }

        let map = ink?(page, t) ?? InkMap(page, text: t)
        if let f = float(label, y: y, page, t, map, box, cols, colX, colR, col, pitch) { return entry(.float, f) }
        return window
    }

    /// Grown from the caption as PDFFigures 2.0 grows its proposals (Clark and Divvala, 2016).
    private static func float(_ label: String, y: CGFloat, _ page: PDFPage, _ t: CiteFinder.PageText, _ ink: InkMap, _ box: CGRect, _ cols: Columns,
                              _ colX: CGFloat, _ colR: CGFloat, _ col: [CiteFinder.Line], _ pitch: CGFloat) -> CGRect? {
        let highest: CGFloat = y + 3 * pitch, lowest: CGFloat = y - box.height * 0.8
        func caption(in ls: [CiteFinder.Line]) -> Int? {
            var best: Int?, distance = CGFloat.infinity
            for k in ls.indices {
                let rect = ls[k].rect
                guard rect.maxY <= highest, rect.midY >= lowest else { continue }
                let line = squeezed(ls[k].text)
                guard captions.contains(where: { opens(line, $0, label) }) else { continue }
                let off = abs(rect.maxY - y)
                if off < distance { distance = off; best = k }
            }
            return best
        }
        var found = caption(in: col), spans = false
        if let k = found, cols.two {
            // a caption over both columns: no more than a word's space across the gutter
            let band = col[k].rect
            let row = t.chars.filter { $0.rect.midY <= band.maxY && $0.rect.midY >= band.minY }.sorted { $0.rect.minX < $1.rect.minX }
            if row.contains(where: { $0.rect.minX < cols.mid && $0.rect.maxX > cols.mid }) { spans = true }
            else if let l = row.last(where: { $0.rect.maxX <= cols.mid }), let n = row.first(where: { $0.rect.minX >= cols.mid }) {
                spans = n.rect.minX - l.rect.maxX < t.height * 0.8
            }
        } else if found == nil, cols.two, caption(in: lines(t, box, cols.left, cols.right)) != nil { spans = true }
        guard found != nil || spans else { return nil }
        // the running head, and the bar it may be set on (Nature's: white type on grey), stands outside every float
        var head = box.maxY - box.height * 0.05
        do {
            var spans: [(top: CGFloat, bottom: CGFloat)] = t.chars.filter { $0.rect.minY > box.maxY - box.height / 4 }.map { ($0.rect.maxY, $0.rect.minY) }
            spans += ink.graphicsRows(box.minX, box.maxX, from: box.maxY - box.height / 4, to: box.maxY).map { ($0 + 0.5, $0 - 0.5) }
            spans.sort { $0.top > $1.top }
            if let first = spans.first {
                var bottom = first.bottom, gapUnder: CGFloat = 0
                for sp in spans.dropFirst() {
                    if bottom - sp.top > pitch * 1.5 { gapUnder = bottom - sp.top; break }
                    bottom = min(bottom, sp.bottom)
                }
                if gapUnder > 0, first.top - bottom <= pitch * 3, bottom > box.maxY - box.height / 6 { head = bottom - 1 }
            }
            // ACM's running head, "CHI '21, …", stands at 8.7% of the page, a figure close under it
            let all = lines(t, box, cols.left, cols.right)
            if let top = all.first, all.count > 4, top.rect.minY > box.maxY - box.height * 0.1, top.rect.minY < head,
               fontSize(page, top.rect) < fontSize(page, all[all.count / 2].rect) * 0.92 { head = top.rect.minY - 1 }
        }
        let foot = box.minY + box.height * 0.04

        func region(_ x: CGFloat, _ r: CGFloat) -> CGRect? {
            let ls = lines(t, box, x, r).filter { $0.rect.minY < head && $0.rect.maxY > foot }
            guard let c = caption(in: ls) else { return nil }
            let cap = ls[c], word = captions.first { opens(squeezed(cap.text), $0, label) } ?? ""
            func gap(_ j: Int) -> CGFloat { ls[j - 1].rect.midY - ls[j].rect.midY }
            /// a line of running text: full, and mostly letters (a plot's row of ticks, "0.0 0.2 0.4", is full but numbers)
            func prose(_ j: Int) -> Bool {
                guard ls.indices.contains(j) else { return false }
                let cs = ls[j].text.filter { !$0.isWhitespace }
                guard ls[j].rect.width >= (r - x) * 0.75, Double(cs.filter(\.isLetter).count) >= 0.6 * Double(max(cs.count, 1)) else { return false }
                // a table's row has its columns' gaps, far wider than a word's space (Nature's tables of words)
                let l = ls[j].rect
                let row = t.chars.filter { l.contains(CGPoint(x: $0.rect.midX, y: $0.rect.midY)) }.map(\.rect).sorted { $0.minX < $1.minX }
                return !zip(row, row.dropFirst()).contains { a, b in
                    b.minX - a.maxX > t.height * 0.85 && !(cols.two && a.maxX < cols.mid + 3 && b.minX > cols.mid - 3)
                }
            }
            /// text over or inside a graphic is the figure's (PDFFigures' GraphicOverlaps)
            func marked(_ j: Int) -> Bool { ls.indices.contains(j) && squeezed(ls[j].text).range(of: "\\([a-h]\\)", options: .regularExpression) != nil }
            func barrier(_ j: Int) -> Bool {
                if marked(j) || (marked(j - 1) && gap(j) <= pitch * 1.3) { return false }
                let sq = squeezed(ls[j].text).uppercased()
                if j != c, captions.contains(where: { w in sq.hasPrefix(w.uppercased()) && sq.dropFirst(w.count).first?.isNumber == true }) { return true }
                return prose(j) && ((prose(j - 1) && !marked(j - 1) && gap(j) <= pitch * 1.3) || (prose(j + 1) && !marked(j + 1) && gap(j + 1) <= pitch * 1.3))
                    && ink.graphicsRows(x, r, from: ls[j].rect.minY, to: ls[j].rect.maxY).isEmpty
            }
            // a caption set smaller than the text ends where the text's size comes back
            let capSize = fontSize(page, cap.rect)
            var capEnd = c
            while capEnd + 1 < ls.count, gap(capEnd + 1) <= pitch * 1.5,
                  capSize == 0 || abs(fontSize(page, ls[capEnd + 1].rect) - capSize) <= capSize * 0.1 { capEnd += 1 }
            let capTop = cap.rect.maxY, capBottom = ls[capEnd].rect.minY

            if word == "Table" || word == "Tab." || word == "Algorithm" || word == "Listing" {
                // algorithm2e and the algorithm package set a rule under the caption; a table's caption may stand over
                // or under it
                let under = ink.rules(x, r, from: capBottom - pitch * 3, to: capBottom)
                let over = ink.rules(x, r, from: capTop, to: capTop + pitch * 3)
                // a table's caption sits nearer its own table than a float beside it
                let below = (ls.filter { $0.rect.maxY < capBottom }.map { capBottom - $0.rect.maxY } + under.map { capBottom - $0 }).min() ?? .infinity
                let above = (ls.filter { $0.rect.minY > capTop }.map { $0.rect.minY - capTop } + over.map { $0 - capTop }).min() ?? .infinity
                let down = word == "Algorithm" || word == "Listing" || (under.isEmpty && over.isEmpty) || below <= above
                var items: [(near: CGFloat, far: CGFloat, rule: Bool, line: Int?)] = []
                for (j, l) in ls.enumerated() where down ? l.rect.maxY < capBottom : l.rect.minY > capTop {
                    items.append(down ? (l.rect.maxY, l.rect.minY, false, j) : (l.rect.minY, l.rect.maxY, false, j))
                }
                let ruled = ink.rules(x, r, from: down ? max(foot, capBottom - box.height * 0.8) : capTop, to: down ? capBottom : min(head, capTop + box.height * 0.8))
                for g in ruled { items.append((g, g, true, nil)) }
                // drawing between them: a table whose words were set as outlines has no text (IEEE's), only drawing
                let lo = down ? max(foot, capBottom - box.height * 0.8) : capTop, hi = down ? capBottom : min(head, capTop + box.height * 0.8)
                for g in ink.graphicsRows(x, r, from: lo, to: hi) where !ruled.contains(where: { abs($0 - g) < 1.5 }) { items.append((g, g, false, nil)) }
                items.sort { down ? $0.near > $1.near : $0.near < $1.near }
                var edge = down ? capBottom : capTop, last = edge, lastRule: CGFloat?, proseRun = 0
                // a bottom rule the map missed, under a link's box, would leave the last row outside
                var content: CGFloat?, frozen = false
                for (n, it) in items.enumerated() {
                    // the space a float keeps from the text; the caption's own space before its body is wider
                    if abs(it.near - edge) > pitch * (n == 0 ? 3 : 1.6) { break }
                    if it.rule { lastRule = it.far; proseRun = 0 }
                    else if let j = it.line, lastRule == nil, n > 0, j + 1 < ls.count, prose(j), prose(j + 1), gap(j + 1) <= pitch * 1.3,
                            ink.graphicsRows(x, r, from: ls[j].rect.minY, to: ls[j].rect.maxY).isEmpty {
                        break   // a table with no rules ends at running text (Nature's)
                    }
                    else if let j = it.line {
                        proseRun = prose(j) ? proseRun + 1 : 0
                        // a table's rows of words end in a rule: three lines of prose with none after them are running text
                        if lastRule != nil, proseRun >= 3 {
                            var more = false, at = it.far, seen = 0
                            for ahead in items[(n + 1)...] {
                                if abs(ahead.near - at) > pitch * 1.6 || seen >= 25 { break }
                                if ahead.rule { more = true; break }
                                if ahead.line != nil { seen += 1 }
                                at = ahead.far
                            }
                            if !more { break }
                        }
                    }
                    edge = down ? min(edge, it.far) : max(edge, it.far); last = edge
                    // two lines of prose together after the last rule (one may be a wordy row)
                    if let j = it.line, lastRule != nil, prose(j), prose(j + 1), gap(j + 1) <= pitch * 1.3 { frozen = true }
                    if !frozen, !it.rule, it.line.map({ !prose($0) }) ?? true { content = it.far }
                }
                var end = lastRule ?? last
                if let lr = lastRule, let cn = content { end = down ? min(lr, cn) : max(lr, cn) }
                // the rule set just over the caption (algorithm2e's, the algorithm package's top rule) belongs to it
                let top = down ? (ink.rules(x, r, from: capTop, to: capTop + pitch).max().map { $0 + 1 } ?? capTop) : end + 1
                let bottom = down ? end - 1 : capBottom
                return CGRect(x: x, y: bottom, width: r - x, height: max(0, top - bottom))
            }

            // an empty band wider than 4.5 lines ends a figure: a caption's space and an axis label under a plot come
            // to nearly 4
            func grow(up: Bool) -> (edge: CGFloat, graphics: Int) {
                var items: [(near: CGFloat, far: CGFloat, stop: Bool)] = []
                for j in ls.indices where up ? (j < c && ls[j].rect.minY > capTop - 1) : (j > capEnd && ls[j].rect.maxY < capBottom + 1) {
                    let l = ls[j].rect
                    items.append(up ? (l.minY, l.maxY, barrier(j)) : (l.maxY, l.minY, barrier(j)))
                }
                let rows = ink.graphicsRows(x, r, from: up ? capTop : foot, to: up ? head : capBottom)
                // in a column, drawing that runs over the gutter is the page's (a bar, a rule across it), not the figure's
                let column = cols.two && r < cols.right - 1
                for g in rows { items.append((g, g, column && ink.at(cols.mid, g))) }
                items.sort { up ? $0.near < $1.near : $0.near > $1.near }
                var edge = up ? capTop : capBottom, graphics = 0, steps: [(gap: CGFloat, before: CGFloat)] = []
                for it in items {
                    if it.stop {
                        // a table's or an algorithm's caption is set over its body: the figure begins under the widest
                        // band between
                        if let j = ls.firstIndex(where: { abs($0.rect.minY - it.near) < 0.5 || abs($0.rect.maxY - it.near) < 0.5 }) {
                            var k = j, opening = squeezed(ls[j].text).uppercased()
                            while k > 0, gap(k) <= pitch * 1.5, !["TABLE", "TAB.", "ALGORITHM", "LISTING", "FIGURE", "FIG."].contains(where: { opening.hasPrefix($0) }) {
                                k -= 1; opening = squeezed(ls[k].text).uppercased()
                            }
                            if ["TABLE", "TAB.", "ALGORITHM", "LISTING"].contains(where: { opening.hasPrefix($0) }), let widest = steps.max(by: { $0.gap < $1.gap }) {
                                edge = widest.before
                            }
                        }
                        break
                    }
                    if abs(it.near - edge) > pitch * 4.5 { break }
                    if it.near == it.far { graphics += 1 }
                    steps.append((abs(it.near - edge), edge))
                    edge = up ? max(edge, it.far) : min(edge, it.far)
                }
                return (edge, graphics)
            }
            let up = grow(up: true), down = grow(up: false)
            // figures are set above their caption, unless nothing is drawn there and something is below
            if up.graphics < 3, down.graphics >= 3 { return CGRect(x: x, y: down.edge - 1, width: r - x, height: max(0, capTop + 1 - down.edge)) }
            return CGRect(x: x, y: capBottom - 1, width: r - x, height: max(0, up.edge + 1 - capBottom))
        }

        if spans { return region(cols.left, cols.right) }
        guard var f = region(colX, colR) else { return nil }
        // across the page: two panels side by side, a short caption at the left
        if cols.two {
            let other = colX < cols.mid ? (cols.mid + 2, cols.right) : (cols.left, cols.mid - 2)
            let beside = lines(t, box, other.0, other.1).filter { $0.rect.midY > f.minY && $0.rect.midY < f.maxY + pitch * 3 }
            let text = beside.filter { l in
                let cs = l.text.filter { !$0.isWhitespace }
                return l.rect.width >= (other.1 - other.0) * 0.75 && Double(cs.filter(\.isLetter).count) >= 0.6 * Double(max(cs.count, 1))
            }.count
            let drawn = ink.graphicsRows(other.0, other.1, from: f.minY, to: f.maxY).count
            // a figure's body stands over its caption; a table's or an algorithm's caption stands on top, so one lower
            // down is a float further down, not beside
            let floatBeside = lines(t, box, other.0, other.1).filter { $0.rect.midY > f.minY - box.height * 0.25 && $0.rect.midY < f.maxY + pitch * 3 }.contains { l in
                let sq = squeezed(l.text).uppercased()
                guard let w = captions.first(where: { w in sq.hasPrefix(w.uppercased()) && sq.dropFirst(w.count).first?.isNumber == true }) else { return false }
                return l.rect.midY > f.minY || w == "Figure" || w == "Fig."
            }
            let across = (!floatBeside && ink.crosses(cols.mid, from: f.minY + 2, to: f.maxY - 2, share: 0.3))
                || (text < 2 && !floatBeside && CGFloat(drawn) >= (f.height * ink.scale) * 0.5)
            if across, let wide = region(cols.left, cols.right) { f = wide }
        }
        return f
    }

    /// The page's drawing: the page rendered in grey, every character's and link's box painted out. Rows run down from
    /// the page's top.
    public final class InkMap {
        let box: CGRect, scale: CGFloat = 1.5, w: Int, h: Int
        private let px: [UInt8]
        init(_ page: PDFPage, text: CiteFinder.PageText) {
            box = page.bounds(for: .mediaBox)
            w = max(1, Int((box.width * scale).rounded(.up))); h = max(1, Int((box.height * scale).rounded(.up)))
            var data = [UInt8](repeating: 255, count: w * h)
            let (bw, bh, s, b) = (w, h, scale, box)
            data.withUnsafeMutableBytes { buf in
                guard let ctx = CGContext(data: buf.baseAddress, width: bw, height: bh, bitsPerComponent: 8, bytesPerRow: bw,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
                ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: bw, height: bh))
                ctx.scaleBy(x: s, y: s); ctx.translateBy(x: -b.minX, y: -b.minY)
                page.draw(with: .mediaBox, to: ctx)
                ctx.setFillColor(gray: 1, alpha: 1)
                for c in text.chars { ctx.fill(c.rect.insetBy(dx: -0.7, dy: -0.7)) }
                // a link's box at its own size: widened, it breaks a table's bottom rule passing under a citation [50]
                for a in page.annotations where a.type == "Link" { ctx.fill(a.bounds.insetBy(dx: -0.5, dy: -0.5)) }
            }
            // pale ink: a pale plot line or a box's tinted ground
            px = data.map { $0 < 215 ? 2 : ($0 < 235 ? 1 : 0) }
        }
        private func row(_ y: CGFloat) -> Int { min(h - 1, max(0, Int(((box.maxY - y) * scale).rounded(.down)))) }
        private func colm(_ x: CGFloat) -> Int { min(w - 1, max(0, Int(((x - box.minX) * scale).rounded(.down)))) }
        private func ys(_ r: Int) -> CGFloat { box.maxY - (CGFloat(r) + 0.5) / scale }
        /// Pale ink counts under 60% of a row only: a tinted ground (Nature's boxes) covers its rows and is no drawing.
        func graphicsRows(_ x: CGFloat, _ r: CGFloat, from lo: CGFloat, to hi: CGFloat) -> [CGFloat] {
            guard hi > lo else { return [] }
            let c0 = colm(x), c1 = colm(r), width = c1 - c0 + 1
            var out: [CGFloat] = []
            for rw in row(hi)...row(lo) {
                var dark = 0, pale = 0, i = rw * w + c0
                while i <= rw * w + c1 { if px[i] == 2 { dark += 1 } else if px[i] == 1 { pale += 1 }; i += 1 }
                if dark >= 2 || (pale >= 2 && Double(pale) < 0.6 * Double(width)) { out.append(ys(rw)) }
            }
            return out
        }
        func at(_ x: CGFloat, _ y: CGFloat) -> Bool {
            let c = colm(x), rw = row(y)
            return px[rw * w + max(0, c - 1)] == 2 || px[rw * w + c] == 2 || px[rw * w + min(w - 1, c + 1)] == 2
        }
        func rules(_ x: CGFloat, _ r: CGFloat, from lo: CGFloat, to hi: CGFloat) -> [CGFloat] {
            guard hi > lo else { return [] }
            let c0 = colm(x), c1 = colm(r), need = Int(Double(c1 - c0) * 0.4)
            func long(_ rw: Int) -> Bool {
                guard rw >= 0, rw < h else { return false }
                // a run of ink, breaks of up to 3 pixels bridged (a rule crossed by a painted-out box, a dashed rule)
                var run = 0, best = 0, blank = 0, i = rw * w + c0
                while i <= rw * w + c1 {
                    if px[i] != 0 { run += blank + 1; blank = 0; best = max(best, run) }
                    else if run > 0, blank < 3 { blank += 1 } else { run = 0; blank = 0 }
                    i += 1
                }
                return best >= need
            }
            var out: [CGFloat] = [], rw = row(hi)
            let last = row(lo)
            while rw <= last {
                if long(rw) {
                    var end = rw
                    while end + 1 <= last, long(end + 1) { end += 1 }
                    if end - rw <= 2, !long(rw - 2), !long(end + 2) { out.append(ys((rw + end) / 2)) }
                    rw = end + 1
                } else { rw += 1 }
            }
            return out
        }
        /// A stray mark or a box's corner near the line is no crossing.
        func crosses(_ x: CGFloat, from lo: CGFloat, to hi: CGFloat, share: Double) -> Bool {
            guard hi > lo else { return false }
            let c = colm(x), r0 = row(hi), r1 = row(lo)
            var n = 0
            for rw in r0...r1 where px[rw * w + max(0, c - 1)] == 2 || px[rw * w + c] == 2 || px[rw * w + min(w - 1, c + 1)] == 2 { n += 1 }
            return Double(n) >= share * Double(r1 - r0 + 1) && n >= 3
        }
    }

   // ---------- mentions with no link (Zotero's object and citation references, Sioyek's smart jump) ----------

    public struct Mention: Equatable, Codable {
        /// `cited`: an author-year citation ("(Ustun, Spangher, and Liu 2019)", "Pearl (2009)"): the first author's
        /// surname, the last's when there are more, how many it names (0 for "et al."), and the year with its letter
        /// ("2020a").
        public enum Kind: Equatable, Codable { case figure, table, algorithm, section, equation, statement(String), citation, cited(String, String?, Int, String) }
        public let kind: Kind, label: String, rect: CGRect
        /// A box on each line, for a mention broken across lines; `rect` holds them all.
        public var lines: [CGRect] = []
        /// Where it starts in its page's text (-1 when not known).
        var place = -1
        /// A numeric citation's text between its brackets ("1–5, 9"), read by `CiteIndex.numbers(of:)`.
        public var written = ""
        /// The range of `written` the pointer is on ("8–9" of "6, 8–9"; any place on a citation that is one range), its
        /// card every reference in it; empty otherwise.
        public var pointed = ""
        public var isCited: Bool { if case .cited = kind { return true } else { return false } }
        public init(kind: Kind, label: String, rect: CGRect, lines: [CGRect] = [], place: Int = -1, written: String = "", pointed: String = "") {
            self.kind = kind; self.label = label; self.rect = rect; self.lines = lines; self.place = place; self.written = written; self.pointed = pointed
        }
        /// The same citation as one of the numbers it stands for.
        func citing(_ n: Int) -> Mention { Mention(kind: kind, label: String(n), rect: rect, lines: lines, place: place, written: written) }
    }

    /// The numbers a numeric citation's text stands for: each number written, and every number in a range ("1–5"). Nil
    /// when a range runs backwards or spans more numbers than the reference list's last, `last` (0 when no list is
    /// found).
    public static func numbers(cited text: String, last: Int) -> [Int]? {
        var out: [Int] = []
        for piece in text.split(separator: ",") {
            let ends = piece.split(whereSeparator: { $0 == "–" || $0 == "-" }).map { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            guard let first = ends.first, let lo = first, ends.count <= 2 else { return nil }
            guard ends.count == 2 else { if !out.contains(lo) { out.append(lo) }; continue }
            guard let hi = ends[1], lo < hi, hi - lo < last else { return nil }
            out += (lo...hi).filter { !out.contains($0) }
        }
        return out.isEmpty ? nil : out
    }
    // the word in any case ("see figure 3"), the label a number or a capital, standing alone ("algorithms that" names
    // nothing); a citation's numbers from 1 ("[0, 1]" is an interval)
    private static let mentionPattern = try! NSRegularExpression(pattern:
        "\\b((?i:Figures?|Figs?\\.?|Tables?|Tabs?\\.|Algorithms?|Algs?\\.|Sections?|Secs?\\.|Appendix|Equations?|Eqs?\\.|Lemmas?|Theorems?|" +
        "Propositions?|Corollar(?:y|ies)|Definitions?|Assumptions?|Remarks?|Examples?))[\\s~]*\\(?([A-Z]?\\.?\\d+(?:\\.\\d+)*[a-z]?|[A-Z](?:\\.\\d+)*)(?![\\p{L}\\d])\\)?" +
        "|§\\s*(\\d+(?:\\.\\d+)*)|\\[([1-9]\\d*(?:\\s*[,–-]\\s*[1-9]\\d*)*)\\]")

    /// A citation in brackets ("[3, 12]") is the number under the point.
    public static func mention(at point: CGPoint, on page: PDFPage) -> Mention? {
        // first a cheap look near the point, 0.16 ms against the word's 0.5 (the character index lands a line or more
        // off down a page, PDFKit's drift, so wide): most of a page names nothing, and this runs at every move over
        // text
        guard let all = page.string as NSString? else { return nil }
        let near = page.characterIndex(at: point)
        guard near >= 0, near < all.length else { return nil }
        let around = NSRange(location: max(0, near - 320), length: min(all.length, near + 320) - max(0, near - 320))
        guard mentionPattern.firstMatch(in: all as String, range: around) != nil || yearPattern.firstMatch(in: all as String, range: around) != nil else { return nil }
        guard let word = page.selectionForWord(at: point), word.numberOfTextRanges(on: page) > 0,
              word.bounds(for: page).insetBy(dx: -1, dy: -1).contains(point) else { return nil }
        let at = word.range(at: 0, on: page), from = max(0, at.location - 120), len = min(all.length - from, at.location - from + at.length + 120)
        guard len > 0 else { return nil }
        return mentions(on: page, in: NSRange(location: from, length: len), at: (at, point)).first
    }

    /// The PDF's own link a mention stands on, the mention's whole text the link's: one target, the author's. Nil when
    /// on none, or on links going to different places ("[3, 12]").
    public static func link(for m: Mention, on page: PDFPage) -> PDFAnnotation? {
        let rects = m.lines.isEmpty ? [m.rect] : m.lines
        let on = page.annotations.filter { a in a.type == "Link" && rects.contains { $0.intersects(a.bounds) } }
        guard let first = on.first, let to = target(of: first) else { return nil }
        for a in on.dropFirst() {
            guard let t = target(of: a), t.page == to.page, t.point.map({ p in to.point.map { hypot($0.x - p.x, $0.y - p.y) < 1 } ?? false }) ?? (to.point == nil) else { return nil }
        }
        return first
    }
    /// The link may start before the words the mention reads ("De Toni et al.", its "De" not read as a name).
    public static func span(of m: Mention, on page: PDFPage) -> [CGRect] {
        let lines = m.lines.isEmpty ? [m.rect] : m.lines
        let links = page.annotations.filter { a in a.type == "Link" && lines.contains { $0.intersects(a.bounds) } }.map(\.bounds)
        return lines.map { l in
            let on = links.filter { $0.intersects(l) }
            let lo = on.map(\.minX).min().map { min($0, l.minX) } ?? l.minX, hi = on.map(\.maxX).max().map { max($0, l.maxX) } ?? l.maxX
            return CGRect(x: lo, y: l.minY, width: hi - lo, height: l.height)
        }
    }
    /// The link the mention takes is the first of its pieces, whichever the pointer is on.
    public static func mention(around a: PDFAnnotation, on page: PDFPage) -> (mention: Mention, link: PDFAnnotation)? {
        guard let m = mention(at: CGPoint(x: a.bounds.midX, y: a.bounds.midY), on: page), let l = link(for: m, on: page) else { return nil }
        return (m, l)
    }

    /// None on one of the PDF's own links (the PDF draws those as it likes); `known` carries what was found, by kind
    /// and label.
    public static func marks(on page: PDFPage, known: inout [String: Bool], index: CiteIndex) -> [Mention] {
        let links = page.annotations.filter { $0.type == "Link" && target(of: $0) != nil }.map(\.bounds)
        // a citation in the reference list is an entry's own label or year ("[Aho et al., 1972]"), not a mention of one
        let i = index.doc.index(for: page)
        func inBibliography(_ m: Mention) -> Bool { (m.isCited || m.kind == .citation) && index.list?.holds(page: i, m.rect) == true }
        var out: [Mention] = []
        for m in index.mentions(on: i) where !links.contains(where: { $0.intersects(m.rect) }) && !inBibliography(m) {
            // refused for its text, whatever its first number finds
            if m.kind == .citation, index.numbers(of: m) == nil { continue }
            let key = "\(m.kind)|\(m.label)"
            let found = known[key] ?? (resolve(m, from: page, index: index) != nil)
            known[key] = found
            if found { out.append(m) }
        }
        return out
    }

    /// Every link marked, whatever the PDF draws, so what opens a card has one sign.
    static func linkMarks(on page: PDFPage, mentions found: [Mention]) -> [[CGRect]] {
        let links = page.annotations.filter { $0.type == "Link" && target(of: $0) != nil }
        guard !links.isEmpty else { return [] }
        var out: [[CGRect]] = [], spanned = Set<ObjectIdentifier>()
        for m in found where link(for: m, on: page) != nil {
            let lines = span(of: m, on: page)
            out.append(lines)
            for a in links where lines.contains(where: { $0.intersects(a.bounds) }) { spanned.insert(ObjectIdentifier(a)) }
        }
        return out + links.filter { !spanned.contains(ObjectIdentifier($0)) }.map { [$0.bounds] }
    }

    public static func mentions(on page: PDFPage) -> [Mention] {
        guard let s = page.string as NSString?, s.length > 0 else { return [] }
        return mentions(on: page, in: NSRange(location: 0, length: s.length), at: nil)
    }

    /// With a word and a point, only those the word stands in.
    private static func mentions(on page: PDFPage, in stretch: NSRange, at: (word: NSRange, point: CGPoint)?) -> [Mention] {
        guard let s = page.string as NSString? else { return [] }
        // the text, a word hyphenated at a line's end joined ("Algo-" "rithm 1"), each character's place on the page kept
        let raw = s.substring(with: stretch) as NSString
        var units: [unichar] = [], place: [Int] = []
        var k = 0
        while k < raw.length {
            let c = raw.character(at: k)
            if c == 45, k + 1 < raw.length, raw.character(at: k + 1) == 10 || raw.character(at: k + 1) == 13 {
                k += 2
                if k < raw.length, raw.character(at: k - 1) == 13, raw.character(at: k) == 10 { k += 1 }
                continue
            }
            units.append(c); place.append(stretch.location + k); k += 1
        }
        let j = NSString(characters: units, length: units.count)
        func onPage(_ r: NSRange) -> NSRange { NSRange(location: place[r.location], length: place[r.location + r.length - 1] + 1 - place[r.location]) }
        func under(_ r: NSRange) -> Bool { at.map { NSIntersectionRange(r, $0.word).length > 0 || NSLocationInRange($0.word.location, r) } ?? true }
        // text the page holds but never shows (HiddenText: a figure's cropped-off page) names nothing
        func shown(_ r: NSRange) -> Bool { !HiddenText.hides(r, on: page) }
        var out: [Mention] = []
        for m in mentionPattern.matches(in: j as String, range: NSRange(location: 0, length: j.length)) {
            let r = onPage(m.range)
            guard under(r), shown(r), let sel = page.selection(for: r) else { continue }
            let rect = sel.bounds(for: page), lines = sel.selectionsByLine().map { $0.bounds(for: page) }
            if m.range(at: 4).location != NSNotFound {
                let inner = j.substring(with: m.range(at: 4)), pointed = at.map { s.substring(with: $0.word).filter(\.isNumber) } ?? ""
                let numbers = inner.split(whereSeparator: { !$0.isNumber }).map(String.init)
                var range = ""
                if let point = at?.point {
                    // the comma-separated pieces, each where it stands on the page
                    let whole = m.range(at: 4)
                    var pieces: [NSRange] = [], from = whole.location
                    for k in whole.location..<NSMaxRange(whole) where j.character(at: k) == 44 { pieces.append(NSRange(location: from, length: k - from)); from = k + 1 }
                    pieces.append(NSRange(location: from, length: NSMaxRange(whole) - from))
                    let on = pieces.count == 1 ? pieces[0] : pieces.first { page.selection(for: onPage($0))?.bounds(for: page).insetBy(dx: -1, dy: -1).contains(point) == true }
                    if let on { let t = j.substring(with: on).trimmingCharacters(in: .whitespacesAndNewlines); if t.contains(where: { $0 == "–" || $0 == "-" }) { range = t } }
                }
                let first = range.split(whereSeparator: { !$0.isNumber }).first.map(String.init)
                out.append(Mention(kind: .citation, label: first ?? (numbers.contains(pointed) ? pointed : (numbers.first ?? "")), rect: rect, lines: lines, place: r.location,
                                   written: inner, pointed: range)); continue
            }
            if m.range(at: 3).location != NSNotFound { out.append(Mention(kind: .section, label: j.substring(with: m.range(at: 3)), rect: rect, lines: lines, place: r.location)); continue }
            let w = j.substring(with: m.range(at: 1)).lowercased(), label = j.substring(with: m.range(at: 2))
            let kind: Mention.Kind
            switch w.first {
            case "f": kind = .figure
            case "t" where w.hasPrefix("tab"): kind = .table
            case "t": kind = .statement("Theorem")
            case "a" where w.hasPrefix("alg"): kind = .algorithm
            case "a" where w.hasPrefix("app"): kind = .section
            case "a": kind = .statement("Assumption")
            case "s": kind = .section
            case "e" where w.hasPrefix("eq"): kind = .equation
            case "e": kind = .statement("Example")
            case "l": kind = .statement("Lemma")
            case "p": kind = .statement("Proposition")
            case "c": kind = .statement("Corollary")
            case "d": kind = .statement("Definition")
            case "r": kind = .statement("Remark")
            default: continue
            }
            out.append(Mention(kind: kind, label: label, rect: rect, lines: lines, place: r.location))
        }
        for m in citedPattern.matches(in: j as String, range: NSRange(location: 0, length: j.length)) {
            let r = onPage(m.range)
            guard under(r), shown(r), let sel = page.selection(for: r) else { continue }
            let rect = sel.bounds(for: page), lines = sel.selectionsByLine().map { $0.bounds(for: page) }
            let surname = j.substring(with: m.range(at: 1))
            let rest = m.range(at: 2).location == NSNotFound ? "" : j.substring(with: m.range(at: 2))
            let names = rest.replacingOccurrences(of: "(?:\\s*,)?\\s+(?:and|&)\\s+", with: ",", options: .regularExpression)
                .split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            var year = j.substring(with: m.range(at: 4)) + (m.range(at: 5).location == NSNotFound ? "" : j.substring(with: m.range(at: 5)))
            // "Smith 2019, 2020", "Karimi et al. 2020a,b": the year under the point, a letter alone taking the first's number
            if let point = at?.point, m.range(at: 6).location != NSNotFound, m.range(at: 6).length > 0 {
                let more = m.range(at: 6), each = try! NSRegularExpression(pattern: "(?:19|20)\\d{2}[a-z]?|[a-z]")
                for e in each.matches(in: j as String, range: more) where page.selection(for: onPage(e.range))?.bounds(for: page).insetBy(dx: -1, dy: -1).contains(point) == true {
                    let y = j.substring(with: e.range)
                    year = y.count == 1 ? j.substring(with: m.range(at: 4)) + y : y
                }
            }
            let etAl = m.range(at: 3).location != NSNotFound && m.range(at: 3).length > 0
            out.append(Mention(kind: .cited(surname, names.last, etAl ? 0 : names.count + 1, year), label: "\(surname) \(year)", rect: rect, lines: lines, place: r.location))
        }
        return out
    }

    private static let yearPattern = try! NSRegularExpression(pattern: "\\b(?:19|20)\\d{2}[a-z]?\\b")
    /// A capitalised word before a year matches too ("In 2019"); only a bibliography's entry makes it a citation.
    private static let citedPattern: NSRegularExpression = {
        let name = "(?:(?:van|von|de|der|den|di|du|da|del|la|le)\\s+)*\\p{Lu}[\\p{L}\\u00A8\\u00B4'’-]+"
        return try! NSRegularExpression(pattern: "(\(name))((?:\\s*,\\s*\(name))*(?:\\s*,?\\s+(?:and|&)\\s+\(name))?)?(\\s+et\\s+al\\.?)?\\s*,?\\s*\\(?((?:19|20)\\d{2})([a-z]?)((?:\\s*,\\s*(?:(?:19|20)\\d{2}[a-z]?|[a-z](?![\\p{L}.])))*)\\)?")
    }()

    /// Letters alone, so a PDF's loose accents ("¨" "´"), hyphens and apostrophes go too.
    static func fold(_ s: some StringProtocol) -> String {
        String(s).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).filter(\.isLetter)
    }
    static func names(_ list: String) -> [String] {
        list.replacingOccurrences(of: "\\s+(?:and|&)\\s+", with: ",", options: .regularExpression).split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty && $0 != "and" && $0 != "&" }
    }

    /// An author-year citation's entry in the reference list (ReferenceList.entry(cited:)), and where a jump lands.
    public static func reference(for m: Mention, index: CiteIndex) -> (entry: CiteFinder.Entry, page: PDFPage, point: CGPoint)? {
        guard let list = index.list, let k = list.entry(cited: m), let p = index.doc.page(at: list.entries[k].top.page) else { return nil }
        return (list.entries[k].card, p, list.entries[k].top.point)
    }

    public static func resolve(_ m: Mention, from page: PDFPage, index: CiteIndex) -> (page: PDFPage, point: CGPoint)? {
        let esc = NSRegularExpression.escapedPattern(for: m.label)
        let pattern: String
        switch m.kind {
        case .figure: pattern = "(?m)^[ \\t]*(?:Figure|Fig\\.|FIGURE|FIG\\.)[ \\t]*\(esc)[ \\t]*[:.|]"
        case .table: pattern = "(?m)^[ \\t]*(?:Table|TABLE|Tab\\.)[ \\t]*\(esc)[ \\t]*[:.|]"
        case .algorithm: pattern = "(?m)^[ \\t]*(?:Algorithm|ALGORITHM)[ \\t]*\(esc)[ \\t]*[:.|]?"
        case .section: pattern = "(?m)^[ \\t]*(?:Appendix[ \\t]+)?\(esc)\\.?[ \\t]+\\p{Lu}"
        case .equation: pattern = "(?m)\\(\(esc)\\)[ \\t]*$"
        case .statement(let w): pattern = "(?mi)^[ \\t]*\(w)[ \\t]+\(esc)[ \\t]*[.(:]"
        case .cited: return reference(for: m, index: index).map { ($0.page, $0.point) }
        case .citation:
            guard index.numbers(of: m) != nil, let list = index.list, let n = Int(m.label), let k = list.entry(number: n),
                  let p = index.doc.page(at: list.entries[k].top.page) else { return nil }
            return (p, list.entries[k].top.point)
        }
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        // the mention is the thing itself (a caption's "Figure 1:", a theorem's "Theorem 1 (", a heading): it names
        // nothing, else a restatement in an appendix would be taken for what it names
        if let s = page.string, m.place >= 0,
           re.matches(in: s, range: NSRange(location: 0, length: (s as NSString).length)).contains(where: { NSLocationInRange(m.place, $0.range) || NSLocationInRange($0.range.location, NSRange(location: m.place, length: 12)) && (page.selection(for: $0.range)?.bounds(for: page).intersects(m.rect) ?? false) }) { return nil }
        let body = fontSize(page, m.rect.insetBy(dx: -60, dy: 0))
        var found: (page: PDFPage, point: CGPoint, size: CGFloat)?
        func look(_ p: PDFPage, _ range: NSRange) -> (page: PDFPage, point: CGPoint)? {
            guard let b = p.selection(for: range)?.bounds(for: p), !b.isEmpty else { return nil }
            if p == page, b.intersects(m.rect) { return nil }
            if HiddenText.hides(range, on: p) { return nil }
            if m.kind == .equation, b.maxX < p.bounds(for: .mediaBox).midX { return nil }   // a number at the column's right, not in the text
            let at = (page: p, point: CGPoint(x: b.minX, y: b.maxY + 1))
            switch m.kind {
            case .section:
                let size = fontSize(p, b)
                if body > 0, size < body * 0.98 { return nil }
                if found == nil || size > found!.size + 0.5 { found = (at.page, at.point, size) }
            default: return at
            }
            return nil
        }
        for l in index.candidates(for: m.kind) {
            guard let p = index.doc.page(at: l.page) else { continue }
            for r in re.matches(in: l.text, range: NSRange(location: 0, length: (l.text as NSString).length)) {
                if let at = look(p, NSRange(location: l.range.location + r.range.location, length: r.range.length)) { return at }
            }
        }
        return found.map { ($0.page, $0.point) }
    }

    struct Columns {
        let left: CGFloat, right: CGFloat, mid: CGFloat, two: Bool
        init(_ t: CiteFinder.PageText, _ box: CGRect) {
            // up to 3% of the characters set apart by 20 points left out (an arXiv stamp, a margin's note); not by
            // percentiles, which on a page of tables cut off the margin's first letters ("able 1:")
            let mins = t.chars.map(\.rect.minX).sorted(), maxs = t.chars.map(\.rect.maxX).sorted()
            func apart(_ xs: [CGFloat]) -> CGFloat? {
                guard xs.count > 1 else { return xs.first }
                let few = max(1, xs.count * 3 / 100)
                for i in 0..<min(few, xs.count - 1) where abs(xs[i + 1] - xs[i]) >= 20 { return xs[i + 1] }
                return xs.first
            }
            let l = apart(mins) ?? box.minX + 50, r = apart(Array(maxs.reversed())) ?? box.maxX - 50
            let centre = (l + r) / 2, allowed = t.chars.count / 200
            var best = 0, bestMid = centre, run = 0
            for xi in stride(from: Int(centre - 50), through: Int(centre + 50), by: 1) {
                let x = CGFloat(xi)
                let crossing = t.chars.reduce(0) { $0 + ($1.rect.minX < x && $1.rect.maxX > x ? 1 : 0) }
                if crossing <= allowed { run += 1; if run > best { best = run; bestMid = x - CGFloat(run) / 2 } } else { run = 0 }
            }
            // the white inside a narrow table looks like a gutter; the columns' lines seldom stand at one height, so
            // each side is counted on its own
            var leftSide = 0, rightSide = 0, across = 0
            if best >= 6 {
                for line in CiteFinder.lines(t, in: box, keepFrom: 0) where line.rect.width > (r - l) * 0.15 {
                    let row = t.chars.filter { line.rect.contains(CGPoint(x: $0.rect.midX, y: $0.rect.midY)) }
                    let leftChars = row.filter { $0.rect.maxX < bestMid }, rightChars = row.filter { $0.rect.minX > bestMid }
                    let lastLeft = leftChars.map(\.rect.maxX).max(), firstRight = rightChars.map(\.rect.minX).min()
                    let crossing = row.contains { $0.rect.minX < bestMid && $0.rect.maxX > bestMid }
                    if crossing { across += 1; continue }
                    if let la = lastLeft, let fr = firstRight, fr - la < t.height * 0.8 { across += 1; continue }
                    // a side counts when the line fills most of it, as a column's lines do (a table's cells are short)
                    let leftSpan: CGFloat = leftChars.isEmpty ? 0 : (lastLeft ?? 0) - (leftChars.map(\.rect.minX).min() ?? 0)
                    let rightSpan: CGFloat = rightChars.isEmpty ? 0 : (rightChars.map(\.rect.maxX).max() ?? 0) - (firstRight ?? 0)
                    if leftSpan >= (bestMid - l) * 0.6 { leftSide += 1 }
                    if rightSpan >= (r - bestMid) * 0.6 { rightSide += 1 }
                }
            }
            let fewer = min(leftSide, rightSide), more = max(leftSide, rightSide)
            left = l; right = r; mid = bestMid
            two = best >= 6 && fewer >= 4 && Double(fewer) >= 0.3 * Double(more) && (leftSide + rightSide) / 2 > across
        }
        /// 2 points either side of the gutter's middle: 6 cut the first letter of IEEE's right column ("ABLE 5.").
        func column(at x: CGFloat) -> (CGFloat, CGFloat) { two ? (x < mid ? (left, mid - 2) : (mid + 2, right)) : (left, right) }
    }

    private static func lines(_ t: CiteFinder.PageText, _ box: CGRect, _ x: CGFloat, _ r: CGFloat) -> [CiteFinder.Line] {
        CiteFinder.lines(t, in: CGRect(x: x - 2, y: box.minY, width: r - x + 4, height: box.height), keepFrom: x + 8, keepLabels: true)
    }
    private static func pitch(_ ls: [CiteFinder.Line]) -> CGFloat {
        let gaps = zip(ls, ls.dropFirst()).map { $0.rect.midY - $1.rect.midY }.filter { $0 > 2 }.sorted()
        return gaps.isEmpty ? 12 : gaps[gaps.count / 4]
    }

    /// The type size of a region: the median point size of its characters, from the selection's fonts (PDFKit keeps the
    /// sizes, though it names every font Helvetica; a selection's boxes barely change with the size). 0 when empty.
    static func fontSize(_ page: PDFPage, _ r: CGRect) -> CGFloat {
        guard let s = page.selection(for: r)?.attributedString, s.length > 0 else { return 0 }
        var sizes: [CGFloat] = []
        s.enumerateAttribute(.font, in: NSRange(location: 0, length: s.length)) { v, range, _ in
            sizes += Array(repeating: (v as? NSFont)?.pointSize ?? 0, count: range.length)
        }
        sizes.sort()
        return sizes[sizes.count / 2]
    }

    static let captions = ["Figure", "Fig.", "Table", "Tab.", "Algorithm", "Listing"]
    static let statements = ["Theorem", "Lemma", "Definition", "Proposition", "Corollary", "Example", "Assumption", "Remark",
                             "Conjecture", "Claim", "Hypothesis", "Problem", "Fact", "Observation", "Property", "Condition", "Axiom"]

    /// A number, a letter alone (an appendix), or a roman numeral alone (IEEE's sections); empty when none.
    static func label(of s: String) -> String {
        let s = s.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: ".:,;"))
        if let m = s.range(of: "([A-Z]\\.)?\\d+(\\.\\d+)*", options: .regularExpression) { return String(s[m]) }
        if s.range(of: "^(Appendix |Section |§)?[A-Z]$", options: .regularExpression) != nil { return String(s.suffix(1)) }
        if s.range(of: "^[IVX]+$", options: .regularExpression) != nil { return s }
        // IEEE's subsection "IV-A": its own letter
        if s.range(of: "^[IVX]+-[A-Z]$", options: .regularExpression) != nil { return String(s.suffix(1)) }
        return ""
    }
    static func squeezed(_ s: String) -> String { s.filter { !$0.isWhitespace } }
    /// "Figure 1" is not "Figure 10", nor "Figure 1.2".
    static func opens(_ line: String, _ word: String, _ label: String) -> Bool {
        let line = line.uppercased(), key = (word + label).uppercased()
        guard line.hasPrefix(key) else { return false }
        let rest = line.dropFirst(key.count)
        guard let next = rest.first else { return true }
        if next.isNumber { return false }
        if next == ".", let after = rest.dropFirst().first, after.isNumber { return false }
        return true
    }
    /// An algorithm's numbered line, "1 t1, …, tn ← Tokenize", is no heading.
    static func isHeading(_ line: String, _ label: String) -> Bool {
        let esc = NSRegularExpression.escapedPattern(for: label)
        if line.range(of: "^(Appendix\\s+)?\(esc)\\.?\\s+\\p{Lu}", options: .regularExpression) != nil { return true }
        // a number set close to its title ("2Method" as PDFKit reads it): the number, then a letter
        let sq = squeezed(line)
        guard label.first?.isNumber == true, sq.hasPrefix(label), let next = sq.dropFirst(label.count).first else { return false }
        // a capital, not a letter with no case: Swift calls ℓ uppercase too (it does not change when uppercased), and
        // an algorithm's line "1 ℓ ← …" would read as section 1's heading
        return next.isUppercase && !next.isLowercase
    }
}
