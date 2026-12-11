// the text a page holds but never shows, clipped away (a figure that is a whole page of its own, cropped to a sliver):
// PDFKit reads it as the page's text and says nothing of clipping, so the drawing is walked with CGPDFScanner, as
// Zotero's pdf.js evaluator keeps the clip as it draws, a form's box narrowing it. Only clipping hides: text in the
// invisible mode stays, as a scanned paper's recognised text stands for the words seen.
import PDFKit

public final class HiddenText {
    /// In the page's points.
    public struct Glyph { let x0, x1, baseline, size: CGFloat }
    public private(set) var hidden: [Glyph] = [], shown: [Glyph] = []
    var isEmpty: Bool { hidden.isEmpty }

    private static let cache = NSCache<PDFPage, HiddenText>()
    /// NSCache: the marks' queue and the main thread both ask.
    public static func of(_ page: PDFPage) -> HiddenText {
        if let known = cache.object(forKey: page) { return known }
        let h = HiddenText()
        if let ref = page.pageRef { h.scan(ref) }
        h.hiddenRows = Dictionary(grouping: h.hidden) { Int(($0.baseline / 4).rounded(.down)) }
        h.shownRows = h.hidden.isEmpty ? [:] : Dictionary(grouping: h.shown) { Int(($0.baseline / 4).rounded(.down)) }
        cache.setObject(h, forKey: page)
        return h
    }

    /// Whether most letters of a stretch of the page's text were drawn outside the clip: a mention there names nothing,
    /// and a caption there is not what a mention names.
    public static func hides(_ r: NSRange, on page: PDFPage) -> Bool {
        let h = of(page)
        guard !h.isEmpty, let s = page.string as NSString? else { return false }
        var letters = 0, gone = 0
        for k in r.location..<min(r.location + r.length, s.length) {
            guard let c = UnicodeScalar(s.character(at: k)), !CharacterSet.whitespacesAndNewlines.contains(c) else { continue }
            letters += 1
            if let b = page.selection(for: NSRange(location: k, length: 1))?.bounds(for: page), h.hides(b) { gone += 1 }
        }
        return gone * 2 > letters
    }
    /// Whether a search's match is text its page never shows; PDFKit's and poppler's search keep such matches, and
    /// Zotero's find too, whose text has no clip.
    public static func hides(_ match: PDFSelection) -> Bool {
        guard let p = match.pages.first, match.numberOfTextRanges(on: p) > 0 else { return false }
        return hides(match.range(at: 0, on: p), on: p)
    }
    /// Whether a character PDFKit read, by its box, is one drawn outside the clip: the glyph nearest it is a hidden
    /// one. Nearest by where it starts and its width first (PDFKit's box starts where the glyph does, to a tenth of a
    /// point, and a copy set at 93 % is narrower), its baseline only a little (the box's height is the line's, at times
    /// twice the type's, so a baseline read from it is a guess); a copy may lie a point from the text shown, so never
    /// "any shown glyph near".
    public func hides(_ box: CGRect) -> Bool {
        guard !hidden.isEmpty, box.width > 0 else { return false }
        let base = box.minY + box.height * 0.22
        func nearest(_ rows: [Int: [Glyph]]) -> CGFloat {
            let k = Int((base / 4).rounded(.down))
            var best = CGFloat.infinity
            for row in (k - 3)...(k + 3) {
                for g in rows[row] ?? [] {
                    best = min(best, abs(g.x0 - box.minX) + 2 * abs((g.x1 - g.x0) - box.width) + 0.25 * abs(g.baseline - base))
                }
            }
            return best
        }
        let h = nearest(hiddenRows)
        return h <= max(1.5, box.height * 0.15) && h < nearest(shownRows)
    }
    /// The glyphs by baseline, 4 points a row: made before the page is shared, as the marks' queue and the main thread
    /// both read them.
    private var hiddenRows: [Int: [Glyph]] = [:], shownRows: [Int: [Glyph]] = [:]

   // ---------- the walk ----------

    private struct Font { var widths: [Int: CGFloat] = [:], firstChar = 0, fallback: CGFloat = 500, twoBytes = false, scale: CGFloat = 0.001 }
    private struct State {
        var ctm = CGAffineTransform.identity
        var clip: CGRect? = nil   // nil: no clip;.null: nothing shows
        var font = Font(), size: CGFloat = 0, charSpace: CGFloat = 0, wordSpace: CGFloat = 0, hScale: CGFloat = 1
        var leading: CGFloat = 0, rise: CGFloat = 0
    }
    private var state = State(), stack: [State] = []
    private var tm = CGAffineTransform.identity, tlm = CGAffineTransform.identity
    private var path: CGRect? = nil, clipping = false
    private var fonts: [CGPDFDictionaryRef: Font] = [:]   // by the font's own dictionary: two forms may each call theirs F1
    private var depth = 0

    private func scan(_ page: CGPDFPage) {
        let cs = CGPDFContentStreamCreateWithPage(page)
        run(cs)
    }
    private func run(_ cs: CGPDFContentStreamRef) {
        guard depth < 8 else { return }
        depth += 1
        let scanner = CGPDFScannerCreate(cs, Self.table, Unmanaged.passUnretained(self).toOpaque())
        CGPDFScannerScan(scanner)
        CGPDFScannerRelease(scanner)
        depth -= 1
    }

    private static func me(_ info: UnsafeMutableRawPointer?) -> HiddenText { Unmanaged<HiddenText>.fromOpaque(info!).takeUnretainedValue() }
    private static func number(_ s: CGPDFScannerRef) -> CGFloat { var v: CGPDFReal = 0; CGPDFScannerPopNumber(s, &v); return CGFloat(v) }
    private static func numbers(_ s: CGPDFScannerRef, _ n: Int) -> [CGFloat] { (0..<n).map { _ in number(s) }.reversed() }

    private func addPoint(_ x: CGFloat, _ y: CGFloat) {
        let p = CGPoint(x: x, y: y).applying(state.ctm)
        path = path.map { $0.union(CGRect(origin: p, size: .zero)) } ?? CGRect(origin: p, size: .zero)
    }
    private func endPath() {
        if clipping, let p = path { state.clip = state.clip.map { $0.intersection(p) } ?? p }
        clipping = false; path = nil
    }
    private func show(_ bytes: UnsafePointer<UInt8>, _ count: Int) {
        let f = state.font, step = f.twoBytes ? 2 : 1
        var i = 0
        while i + step <= count {
            let code = f.twoBytes ? Int(bytes[i]) << 8 | Int(bytes[i + 1]) : Int(bytes[i])
            let w = (f.widths[code] ?? f.fallback) * f.scale
            let advance = (w * state.size + state.charSpace + (step == 1 && code == 32 ? state.wordSpace : 0)) * state.hScale
            let m = tm.concatenating(state.ctm)
            let start = CGPoint(x: 0, y: state.rise).applying(m), end = CGPoint(x: w * state.size * state.hScale, y: state.rise).applying(m)
            let size = abs(CGPoint(x: 0, y: state.size).applying(CGAffineTransform(a: m.a, b: m.b, c: m.c, d: m.d, tx: 0, ty: 0)).y)
            if size > 0.5 {
                let g = Glyph(x0: min(start.x, end.x), x1: max(start.x, end.x), baseline: start.y, size: size)
                let box = CGRect(x: g.x0, y: g.baseline - size * 0.25, width: max(g.x1 - g.x0, 0.1), height: size)
                let seen = state.clip.map { !$0.isNull && $0.intersects(box) } ?? true
                if seen { shown.append(g) } else { hidden.append(g) }
            }
            tm = CGAffineTransform(translationX: advance, y: 0).concatenating(tm)
            i += step
        }
    }
    private func font(named name: String, in cs: CGPDFContentStreamRef) -> Font {
        var dict: CGPDFDictionaryRef?
        if let obj = CGPDFContentStreamGetResource(cs, "Font", name) { CGPDFObjectGetValue(obj, .dictionary, &dict) }
        guard let d = dict else { return Font() }
        let key = d
        if let f = fonts[key] { return f }
        var f = Font()
        do {
            var sub: UnsafePointer<CChar>?
            CGPDFDictionaryGetName(d, "Subtype", &sub)
            let subtype = sub.map { String(cString: $0) } ?? ""
            if subtype == "Type0" {
                f.twoBytes = true; f.fallback = 1000
                var arr: CGPDFArrayRef?, desc: CGPDFDictionaryRef?
                if CGPDFDictionaryGetArray(d, "DescendantFonts", &arr), let a = arr, CGPDFArrayGetDictionary(a, 0, &desc), let c = desc {
                    var dw: CGPDFReal = 1000
                    if CGPDFDictionaryGetNumber(c, "DW", &dw) { f.fallback = CGFloat(dw) }
                    var w: CGPDFArrayRef?
                    if CGPDFDictionaryGetArray(c, "W", &w), let w {
                        var k = 0, n = CGPDFArrayGetCount(w)
                        while k < n {
                            var first: CGPDFReal = 0; CGPDFArrayGetNumber(w, k, &first)
                            var list: CGPDFArrayRef?
                            if CGPDFArrayGetArray(w, k + 1, &list), let list {
                                for j in 0..<CGPDFArrayGetCount(list) { var v: CGPDFReal = 0; CGPDFArrayGetNumber(list, j, &v); f.widths[Int(first) + j] = CGFloat(v) }
                                k += 2
                            } else {
                                var last: CGPDFReal = 0, v: CGPDFReal = 0
                                CGPDFArrayGetNumber(w, k + 1, &last); CGPDFArrayGetNumber(w, k + 2, &v)
                                if last >= first, last - first < 70000 { for c in Int(first)...Int(last) { f.widths[c] = CGFloat(v) } }
                                k += 3
                            }
                            n = CGPDFArrayGetCount(w)
                        }
                    }
                }
            } else {
                var first: CGPDFInteger = 0
                CGPDFDictionaryGetInteger(d, "FirstChar", &first); f.firstChar = Int(first)
                var w: CGPDFArrayRef?
                if CGPDFDictionaryGetArray(d, "Widths", &w), let w {
                    for j in 0..<CGPDFArrayGetCount(w) { var v: CGPDFReal = 0; CGPDFArrayGetNumber(w, j, &v); f.widths[f.firstChar + j] = CGFloat(v) }
                }
                if subtype == "Type3" {   // widths in glyph space, the font's matrix taking them to text space
                    var m: CGPDFArrayRef?, a: CGPDFReal = 0.001
                    if CGPDFDictionaryGetArray(d, "FontMatrix", &m), let m { CGPDFArrayGetNumber(m, 0, &a) }
                    f.scale = CGFloat(a)
                }
            }
        }
        fonts[key] = f
        return f
    }
    private func form(named name: String, in cs: CGPDFContentStreamRef) {
        guard let obj = CGPDFContentStreamGetResource(cs, "XObject", name) else { return }
        var stream: CGPDFStreamRef?
        guard CGPDFObjectGetValue(obj, .stream, &stream), let stream, let d = CGPDFStreamGetDictionary(stream) else { return }
        var sub: UnsafePointer<CChar>?
        guard CGPDFDictionaryGetName(d, "Subtype", &sub), let sub, String(cString: sub) == "Form" else { return }
        stack.append(state)
        var m: CGPDFArrayRef?
        if CGPDFDictionaryGetArray(d, "Matrix", &m), let m, CGPDFArrayGetCount(m) == 6 {
            let v = (0..<6).map { i -> CGFloat in var x: CGPDFReal = 0; CGPDFArrayGetNumber(m, i, &x); return CGFloat(x) }
            state.ctm = CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5]).concatenating(state.ctm)
        }
        var b: CGPDFArrayRef?
        if CGPDFDictionaryGetArray(d, "BBox", &b), let b, CGPDFArrayGetCount(b) == 4 {
            let v = (0..<4).map { i -> CGFloat in var x: CGPDFReal = 0; CGPDFArrayGetNumber(b, i, &x); return CGFloat(x) }
            let box = CGRect(x: min(v[0], v[2]), y: min(v[1], v[3]), width: abs(v[2] - v[0]), height: abs(v[3] - v[1])).applying(state.ctm)
            state.clip = state.clip.map { $0.intersection(box) } ?? box
        }
        var res: CGPDFDictionaryRef?
        CGPDFDictionaryGetDictionary(d, "Resources", &res)
        let inner = CGPDFContentStreamCreateWithStream(stream, res ?? d, cs)   // with no resources of its own, its parent's
        let (savedTm, savedTlm) = (tm, tlm)
        run(inner)
        CGPDFContentStreamRelease(inner)
        (tm, tlm) = (savedTm, savedTlm)
        state = stack.popLast() ?? State()
    }

    private static let table: CGPDFOperatorTableRef = {
        let t = CGPDFOperatorTableCreate()!
        func on(_ op: String, _ f: @escaping CGPDFOperatorCallback) { CGPDFOperatorTableSetCallback(t, op, f) }
        on("q") { _, i in let h = me(i); h.stack.append(h.state) }
        on("Q") { _, i in let h = me(i); if let s = h.stack.popLast() { h.state = s } }
        on("cm") { s, i in
            let h = me(i), v = numbers(s, 6)
            h.state.ctm = CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5]).concatenating(h.state.ctm)
        }
        // the path, for its clip: its box on the page
        on("m") { s, i in let v = numbers(s, 2); me(i).addPoint(v[0], v[1]) }
        on("l") { s, i in let v = numbers(s, 2); me(i).addPoint(v[0], v[1]) }
        on("c") { s, i in let v = numbers(s, 6); let h = me(i); h.addPoint(v[0], v[1]); h.addPoint(v[2], v[3]); h.addPoint(v[4], v[5]) }
        on("v") { s, i in let v = numbers(s, 4); let h = me(i); h.addPoint(v[0], v[1]); h.addPoint(v[2], v[3]) }
        on("y") { s, i in let v = numbers(s, 4); let h = me(i); h.addPoint(v[0], v[1]); h.addPoint(v[2], v[3]) }
        on("re") { s, i in let v = numbers(s, 4); let h = me(i); h.addPoint(v[0], v[1]); h.addPoint(v[0] + v[2], v[1] + v[3]) }
        on("W") { _, i in me(i).clipping = true }
        on("W*") { _, i in me(i).clipping = true }
        for op in ["n", "f", "F", "f*", "S", "s", "B", "B*", "b", "b*"] { on(op) { _, i in me(i).endPath() } }
        // the text
        on("BT") { _, i in let h = me(i); h.tm = .identity; h.tlm = .identity }
        on("Tf") { s, i in
            let h = me(i); h.state.size = number(s)
            var name: UnsafePointer<CChar>?
            if CGPDFScannerPopName(s, &name), let name { h.state.font = h.font(named: String(cString: name), in: CGPDFScannerGetContentStream(s)) }
        }
        on("Tc") { s, i in me(i).state.charSpace = number(s) }
        on("Tw") { s, i in me(i).state.wordSpace = number(s) }
        on("Tz") { s, i in me(i).state.hScale = number(s) / 100 }
        on("TL") { s, i in me(i).state.leading = number(s) }
        on("Ts") { s, i in me(i).state.rise = number(s) }
        on("Td") { s, i in let v = numbers(s, 2); let h = me(i); h.tlm = CGAffineTransform(translationX: v[0], y: v[1]).concatenating(h.tlm); h.tm = h.tlm }
        on("TD") { s, i in let v = numbers(s, 2); let h = me(i); h.state.leading = -v[1]; h.tlm = CGAffineTransform(translationX: v[0], y: v[1]).concatenating(h.tlm); h.tm = h.tlm }
        on("Tm") { s, i in let v = numbers(s, 6); let h = me(i); h.tlm = CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5]); h.tm = h.tlm }
        on("T*") { _, i in let h = me(i); h.tlm = CGAffineTransform(translationX: 0, y: -h.state.leading).concatenating(h.tlm); h.tm = h.tlm }
        on("Tj") { s, i in
            var str: CGPDFStringRef?
            if CGPDFScannerPopString(s, &str), let str, let p = CGPDFStringGetBytePtr(str) { me(i).show(p, CGPDFStringGetLength(str)) }
        }
        on("'") { s, i in
            let h = me(i); h.tlm = CGAffineTransform(translationX: 0, y: -h.state.leading).concatenating(h.tlm); h.tm = h.tlm
            var str: CGPDFStringRef?
            if CGPDFScannerPopString(s, &str), let str, let p = CGPDFStringGetBytePtr(str) { h.show(p, CGPDFStringGetLength(str)) }
        }
        on("\"") { s, i in
            let h = me(i)
            var str: CGPDFStringRef?
            let ok = CGPDFScannerPopString(s, &str)
            h.state.charSpace = number(s); h.state.wordSpace = number(s)
            h.tlm = CGAffineTransform(translationX: 0, y: -h.state.leading).concatenating(h.tlm); h.tm = h.tlm
            if ok, let str, let p = CGPDFStringGetBytePtr(str) { h.show(p, CGPDFStringGetLength(str)) }
        }
        on("TJ") { s, i in
            let h = me(i)
            var arr: CGPDFArrayRef?
            guard CGPDFScannerPopArray(s, &arr), let arr else { return }
            for k in 0..<CGPDFArrayGetCount(arr) {
                var str: CGPDFStringRef?, n: CGPDFReal = 0
                if CGPDFArrayGetString(arr, k, &str), let str, let p = CGPDFStringGetBytePtr(str) { h.show(p, CGPDFStringGetLength(str)) }
                else if CGPDFArrayGetNumber(arr, k, &n) {
                    h.tm = CGAffineTransform(translationX: -CGFloat(n) / 1000 * h.state.size * h.state.hScale, y: 0).concatenating(h.tm)
                }
            }
        }
        on("Do") { s, i in
            var name: UnsafePointer<CChar>?
            if CGPDFScannerPopName(s, &name), let name { me(i).form(named: String(cString: name), in: CGPDFScannerGetContentStream(s)) }
        }
        return t
    }()
}
