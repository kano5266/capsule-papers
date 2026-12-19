// PDFKit reads a word break only where the gap between two glyphs is wider than half the width the font's /Widths gives
// code 32, whatever glyph code 32 is in that font, or none (measured on PDFs made for it: a gap breaks past 250 with
// code 32 at 500, past 500 at 1000). A font that never draws code 32 can carry any width there: Acrobat Distiller's
// filler of 500, T1 encoding's visible space at 500 (Ma 2026's TeX Gyre Termes), Gulliver's 1000 (Vlachas 2020). Where
// the page draws a word's gap that such a width hides, PDFKit is handed the file with that one width set to a quarter
// em, as an update appended to its bytes: nothing drawn moves, since the font never shows code 32, and the file on disk
// is not touched by reading it.
import Foundation
import PDFKit

public enum SpaceWidths {
    /// PDFKit's document for the file, read as `PDFDocument(url:)` reads it unless one of its fonts has the fault.
    public static func document(at url: URL) -> PDFDocument? {
        if let cg = CGPDFDocument(url as CFURL), case let found = faults(in: cg), !found.isEmpty,
           let data = try? Data(contentsOf: url), let fixed = corrected(data, found), let doc = FileDocument(data: fixed) {
            doc.file = url
            return doc
        }
        return PDFDocument(url: url)
    }
    /// The same for a file's bytes already read; `url`, the file they were read from, is the document's.
    public static func document(data: Data, url: URL? = nil) -> PDFDocument? {
        if let fixed = corrected(data), let doc = FileDocument(data: fixed) {
            doc.file = url
            return doc
        }
        return PDFDocument(data: data)
    }

    /// Read from corrected bytes, it is still its file's: the reader's copies on other queues open the file by it.
    final class FileDocument: PDFDocument {
        var file: URL?
        override var documentURL: URL? { file ?? super.documentURL }
    }

    /// The file's bytes with the faulty widths corrected, nil when it has none or the correction cannot be made and
    /// read back exactly.
    public static func corrected(_ data: Data) -> Data? { corrected(data, nil) }
    static func corrected(_ data: Data, _ known: Set<Key>?) -> Data? {
        guard let provider = CGDataProvider(data: data as CFData), let cg = CGPDFDocument(provider), !cg.isEncrypted else { return nil }
        let found = known ?? faults(in: cg)
        guard !found.isEmpty, let file = RawFile(data) else { return nil }
        var changed: [Int: String] = [:]
        for (number, text) in file.objects where text.contains("/BaseFont") && text.contains("/Widths") {
            guard let key = Key(text, file), found.contains(key) else { continue }
            if let m = widthsInline.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) {
                guard let array = replacing(32 - key.firstChar, in: (text as NSString).substring(with: m.range(at: 1)), by: space) else { continue }
                changed[number] = (text as NSString).replacingCharacters(in: m.range(at: 1), with: array)
            } else if let ref = key.widthsObject, let array = file.objects[ref], let made = replacing(32 - key.firstChar, in: array, by: space) {
                changed[ref] = made
            }
        }
        guard !changed.isEmpty, let out = file.appending(changed),
              let p = CGDataProvider(data: out as CFData), let back = CGPDFDocument(p),
              readsBack(back, cg) else { return nil }
        return out
    }

   // ---------- the fault, read through CoreGraphics ----------

    /// A font by what its dictionary says of its widths: two dictionaries alike here are corrected alike.
    struct Key: Hashable {
        let name: String, firstChar: Int, count: Int, width32: Int
        var widthsObject: Int? = nil
        static func == (a: Key, b: Key) -> Bool { a.name == b.name && a.firstChar == b.firstChar && a.count == b.count && a.width32 == b.width32 }
        func hash(into h: inout Hasher) { h.combine(name); h.combine(firstChar); h.combine(count); h.combine(width32) }
    }

    /// The width code 32 is given: half of it, 0.125 em, is under every word's gap in the 312 PDFs of Papers' and
    /// Zotero's libraries (0.17 em at the least) and over a glyph's kern or italic correction. Not the program's own
    /// space: a Type 1 program gives CoreGraphics no advances, Vlachas 2020's and Ma 2026's subsets have no space
    /// glyph, and with no width PDFKit's own measure for such a font runs words together (Berry & Das 2023's CMR12).
    static let space = 250

    /// The faulty fonts: fonts that never draw code 32 and draw a gap wider than half of `space` that half of their
    /// code 32's width hides. A font alike in its key to one that draws code 32 is left alone.
    static func faults(in doc: CGPDFDocument) -> Set<Key> {
        // the pages' own fonts, a figure's form's left out: resolving every image and form to find its fonts took 50 ms
        // on a paper of 29 pages (Kubota 2024), its pages' fonts alone 2
        var fonts: [CGPDFDictionaryRef: Key] = [:]
        guard doc.numberOfPages > 0 else { return [] }
        for i in 1...doc.numberOfPages {
            guard let page = doc.page(at: i)?.dictionary else { continue }
            var r: CGPDFDictionaryRef?, f: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(page, "Resources", &r), let r, CGPDFDictionaryGetDictionary(r, "Font", &f), let f else { continue }
            CGPDFDictionaryApplyBlock(f, { _, obj, _ in
                var d: CGPDFDictionaryRef?
                if CGPDFObjectGetValue(obj, .dictionary, &d), let d, fonts[d] == nil, let key = key(of: d) { fonts[d] = key }
                return true
            }, nil)
        }
        guard !fonts.isEmpty else { return [] }
        let drawing = Usage(fonts.mapValues(\.width32))
        for i in 1...doc.numberOfPages where drawing.drawn.count < fonts.count { if let page = doc.page(at: i) { drawing.scan(page) } }
        let faulty = fonts.filter { !drawing.drawn.contains($0.key) && drawing.hidden.contains($0.key) }
        let refused = Set(fonts.filter { faulty[$0.key] == nil }.map(\.value))
        return Set(faulty.values).subtracting(refused)
    }

    static func key(of d: CGPDFDictionaryRef) -> Key? {
        guard let sub = name(d, "Subtype"), ["Type1", "MMType1", "TrueType"].contains(sub), let base = name(d, "BaseFont") else { return nil }
        var first: CGPDFInteger = 0, w: CGPDFArrayRef?
        guard CGPDFDictionaryGetInteger(d, "FirstChar", &first), first <= 32,
              CGPDFDictionaryGetArray(d, "Widths", &w), let w, 32 - first < CGPDFArrayGetCount(w) else { return nil }
        var v: CGPDFReal = 0
        guard CGPDFArrayGetNumber(w, 32 - first, &v), v > CGFloat(space) else { return nil }
        return Key(name: base, firstChar: first, count: CGPDFArrayGetCount(w), width32: Int(v.rounded()))
    }
    static func name(_ d: CGPDFDictionaryRef, _ k: String) -> String? {
        var s: UnsafePointer<CChar>?
        return CGPDFDictionaryGetName(d, k, &s) ? s.map { String(cString: $0) } : nil
    }

    /// Which of the fonts, each with its code 32's width, draw code 32 somewhere on the pages or in their forms, and
    /// which draw a gap in a TJ array that half of `space` reads as a word's and half of that width does not.
    final class Usage {
        let watched: [CGPDFDictionaryRef: Int]
        var drawn = Set<CGPDFDictionaryRef>(), hidden = Set<CGPDFDictionaryRef>()
        var current: CGPDFDictionaryRef?, saved: [CGPDFDictionaryRef?] = [], depth = 0
        init(_ w: [CGPDFDictionaryRef: Int]) { watched = w }
        func scan(_ page: CGPDFPage) { let cs = CGPDFContentStreamCreateWithPage(page); run(cs); CGPDFContentStreamRelease(cs) }
        func run(_ cs: CGPDFContentStreamRef) {
            guard depth < 8 else { return }
            depth += 1
            let s = CGPDFScannerCreate(cs, Self.table, Unmanaged.passUnretained(self).toOpaque())
            CGPDFScannerScan(s); CGPDFScannerRelease(s)
            depth -= 1
        }
        func show(_ str: CGPDFStringRef) {
            guard let f = current, watched[f] != nil, !drawn.contains(f), let p = CGPDFStringGetBytePtr(str) else { return }
            if UnsafeBufferPointer(start: p, count: CGPDFStringGetLength(str)).contains(32) { drawn.insert(f) }
        }
        func gap(_ adjustment: CGPDFReal) {
            guard let f = current, let w = watched[f], -adjustment * 2 > CGFloat(space), -adjustment * 2 <= CGFloat(w) else { return }
            hidden.insert(f)
        }
        /// Whether a form's resources, or a form's inside them, can hold one of the fonts: a figure's form is scanned
        /// only then (Vlachas 2020's forms took 29 ms of its 37, another paper's 190 of 200). A form with no resources
        /// of its own uses those of what draws it.
        func reaches(_ resources: CGPDFDictionaryRef?, depth: Int = 0) -> Bool {
            guard let resources, depth < 8 else { return true }
            var found = false
            var f: CGPDFDictionaryRef?, x: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(resources, "Font", &f), let f {
                CGPDFDictionaryApplyBlock(f, { _, obj, _ in
                    var d: CGPDFDictionaryRef?
                    if CGPDFObjectGetValue(obj, .dictionary, &d), let d, self.watched[d] != nil { found = true }
                    return !found
                }, nil)
            }
            if !found, CGPDFDictionaryGetDictionary(resources, "XObject", &x), let x {
                CGPDFDictionaryApplyBlock(x, { _, obj, _ in
                    var st: CGPDFStreamRef?, inner: CGPDFDictionaryRef?
                    guard CGPDFObjectGetValue(obj, .stream, &st), let st, let d = CGPDFStreamGetDictionary(st),
                          SpaceWidths.name(d, "Subtype") == "Form" else { return true }
                    found = CGPDFDictionaryGetDictionary(d, "Resources", &inner) && self.reaches(inner, depth: depth + 1)
                    return !found
                }, nil)
            }
            return found
        }
        static func me(_ i: UnsafeMutableRawPointer?) -> Usage { Unmanaged<Usage>.fromOpaque(i!).takeUnretainedValue() }
        static let table: CGPDFOperatorTableRef = {
            let t = CGPDFOperatorTableCreate()!
            func on(_ op: String, _ f: @escaping CGPDFOperatorCallback) { CGPDFOperatorTableSetCallback(t, op, f) }
            on("Tf") { s, i in
                var size: CGPDFReal = 0, n: UnsafePointer<CChar>?, d: CGPDFDictionaryRef?
                CGPDFScannerPopNumber(s, &size)
                if CGPDFScannerPopName(s, &n), let n, let obj = CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(s), "Font", n) {
                    CGPDFObjectGetValue(obj, .dictionary, &d)
                }
                me(i).current = d
            }
            on("q") { _, i in let h = me(i); h.saved.append(h.current) }
            on("Q") { _, i in let h = me(i); if let f = h.saved.popLast() { h.current = f } }
            for op in ["Tj", "'"] { on(op) { s, i in var str: CGPDFStringRef?; if CGPDFScannerPopString(s, &str), let str { me(i).show(str) } } }
            on("\"") { s, i in var str: CGPDFStringRef?; if CGPDFScannerPopString(s, &str), let str { me(i).show(str) } }
            on("TJ") { s, i in
                var a: CGPDFArrayRef?
                guard CGPDFScannerPopArray(s, &a), let a else { return }
                for k in 0..<CGPDFArrayGetCount(a) {
                    var str: CGPDFStringRef?, v: CGPDFReal = 0
                    if CGPDFArrayGetString(a, k, &str), let str { me(i).show(str) } else if CGPDFArrayGetNumber(a, k, &v) { me(i).gap(v) }
                }
            }
            on("Do") { s, i in
                let cs = CGPDFScannerGetContentStream(s)
                var n: UnsafePointer<CChar>?, st: CGPDFStreamRef?
                guard CGPDFScannerPopName(s, &n), let n, let obj = CGPDFContentStreamGetResource(cs, "XObject", n),
                      CGPDFObjectGetValue(obj, .stream, &st), let st, let d = CGPDFStreamGetDictionary(st),
                      SpaceWidths.name(d, "Subtype") == "Form" else { return }
                var res: CGPDFDictionaryRef?
                CGPDFDictionaryGetDictionary(d, "Resources", &res)
                let h = me(i)
                guard h.reaches(res) else { return }
                let inner = CGPDFContentStreamCreateWithStream(st, res ?? d, cs)
                let font = h.current
                h.run(inner)
                h.current = font
                CGPDFContentStreamRelease(inner)
            }
            return t
        }()
    }

    /// Whether the corrected file reads as the original but for the corrected widths: every font's widths the same,
    /// code 32's in the faulty ones `space`.
    static func readsBack(_ back: CGPDFDocument, _ original: CGPDFDocument) -> Bool {
        guard back.numberOfPages == original.numberOfPages else { return false }
        func widths(_ doc: CGPDFDocument) -> [[String: [CGFloat]]] {
            (1...max(1, doc.numberOfPages)).map { i in
                var out: [String: [CGFloat]] = [:]
                guard let page = doc.page(at: i)?.dictionary else { return out }
                var r: CGPDFDictionaryRef?, f: CGPDFDictionaryRef?
                guard CGPDFDictionaryGetDictionary(page, "Resources", &r), let r, CGPDFDictionaryGetDictionary(r, "Font", &f), let f else { return out }
                CGPDFDictionaryApplyBlock(f, { k, obj, _ in
                    var d: CGPDFDictionaryRef?, w: CGPDFArrayRef?, first: CGPDFInteger = 0
                    guard CGPDFObjectGetValue(obj, .dictionary, &d), let d else { return true }
                    CGPDFDictionaryGetInteger(d, "FirstChar", &first)
                    var list: [CGFloat] = [CGFloat(first)]
                    if CGPDFDictionaryGetArray(d, "Widths", &w), let w {
                        for j in 0..<CGPDFArrayGetCount(w) { var v: CGPDFReal = 0; CGPDFArrayGetNumber(w, j, &v); list.append(v) }
                    }
                    out[String(cString: k)] = list
                    return true
                }, nil)
                return out
            }
        }
        let was = widths(original), now = widths(back)
        guard was.count == now.count else { return false }
        for (a, b) in zip(was, now) {
            guard a.keys.sorted() == b.keys.sorted() else { return false }
            for (k, wa) in a {
                guard let wb = b[k], wa.count == wb.count else { return false }
                for j in 0..<wa.count where wa[j] != wb[j] {
                    // only code 32's entry, and only to a fault's space
                    guard j == 32 - Int(wa[0]) + 1, Int(wb[j]) == space else { return false }
                }
            }
        }
        return true
    }

   // ---------- the file's own objects, for the update ----------

    static let widthsInline = try! NSRegularExpression(pattern: "/Widths\\s*\\[([^\\]]*)\\]")
    static let number = try! NSRegularExpression(pattern: "[-+]?(?:\\d+\\.?\\d*|\\.\\d+)")

    /// The array's text with its entry `index` set to `value`, nil if it has no such entry.
    static func replacing(_ index: Int, in array: String, by value: Int) -> String? {
        let ns = array as NSString
        let all = number.matches(in: array, range: NSRange(location: 0, length: ns.length))
        guard index >= 0, index < all.count else { return nil }
        return ns.replacingCharacters(in: all[index].range, with: String(value))
    }

    /// The file's objects that can be a font's widths, by number: dictionaries naming /Widths and arrays, those in
    /// object streams too (one written outside a stream taken first); and what its last trailer says.
    struct RawFile {
        let data: Data
        var objects: [Int: String] = [:], outside = Set<Int>()
        var size = 0, prev = 0, root = "", info: String?, id: String?, streamed = false

        init?(_ data: Data) {
            self.data = data
            // the bytes searched, never the file as text: a regular expression over a paper of 40 MB of pictures took a
            // second
            var streams: [(dict: String, at: Int)] = []
            var i = 0
            while let o = Self.find("obj", in: data, from: i) {
                i = o + 3
                guard let number = Self.header(before: o, in: data) else { continue }
                let end = Self.find("endobj", in: data, from: i) ?? data.count
                var body = i..<end
                if let s = Self.find("stream", in: data, from: i, to: end) { body = i..<s }
                if body.upperBound < end, Self.find("/ObjStm", in: data, from: body.lowerBound, to: body.upperBound) != nil {
                    streams.append((Self.text(body, of: data), body.upperBound))
                }
                outside.insert(number)
                objects[number] = Self.widthsLike(body, in: data) ? Self.text(body, of: data).trimmingCharacters(in: .whitespacesAndNewlines) : nil
                i = min(end + 6, data.count)
            }
            for s in streams { unpack(s.dict, at: s.at) }
            var sx: Int?, from = max(0, data.count - 4096)
            while let x = Self.find("startxref", in: data, from: from) { sx = x; from = x + 9 }
            guard let sx, let at = Int(Self.text(sx + 9..<min(sx + 40, data.count), of: data)
                    .trimmingCharacters(in: .whitespacesAndNewlines).prefix { $0.isNumber }), at < data.count else { return nil }
            prev = at
            let trailer: String
            if Self.text(at..<min(at + 4, data.count), of: data) == "xref" {
                guard let t = Self.find("trailer", in: data, from: at) else { return nil }
                trailer = Self.text(t + 7..<min(t + 4007, data.count), of: data)
            } else {
                guard let s = Self.find("stream", in: data, from: at) else { return nil }
                trailer = Self.text(at..<s, of: data)
                streamed = true
            }
            guard trailer.range(of: "/Encrypt") == nil,
                  let size = Self.first("/Size\\s+(\\d+)", in: trailer).flatMap({ Int($0) }),
                  let root = Self.first("/Root\\s+(\\d+\\s+\\d+\\s+R)", in: trailer) else { return nil }
            self.size = size; self.root = root
            info = Self.first("/Info\\s+(\\d+\\s+\\d+\\s+R)", in: trailer)
            id = Self.first("/ID\\s*(\\[[^\\]]*\\])", in: trailer)
        }

        /// Where `word` is first in the bytes from `from` to `to`.
        static func find(_ word: StaticString, in data: Data, from: Int, to: Int? = nil) -> Int? {
            let to = min(to ?? data.count, data.count)
            guard from < to else { return nil }
            return data.withUnsafeBytes { raw -> Int? in
                guard let base = raw.baseAddress else { return nil }
                return memmem(base + from, to - from, word.utf8Start, word.utf8CodeUnitCount).map { UnsafeRawPointer($0) - base }
            }
        }
        /// Whether the object written there can be a font's widths: a dictionary naming /Widths, or an array.
        static func widthsLike(_ range: Range<Int>, in data: Data) -> Bool {
            find("/Widths", in: data, from: range.lowerBound, to: range.upperBound) != nil
                || data[data.startIndex + range.lowerBound..<data.startIndex + range.upperBound].first { ![0, 9, 10, 12, 13, 32].contains($0) } == 91
        }
        static func text(_ range: Range<Int>, of data: Data) -> String {
            String(data: data.subdata(in: range), encoding: .isoLatin1) ?? ""
        }
        /// The object's number when the "obj" at `o` ends a header "number generation obj".
        static func header(before o: Int, in data: Data) -> Int? {
            func at(_ k: Int) -> UInt8 { k >= 0 ? data[data.startIndex + k] : 0 }
            func white(_ k: Int) -> Bool { [0, 9, 10, 12, 13, 32].contains(at(k)) && k >= 0 }
            func digit(_ k: Int) -> Bool { (48...57).contains(at(k)) }
            var k = o - 1
            guard white(k) else { return nil }
            while white(k) { k -= 1 }
            guard digit(k) else { return nil }
            while digit(k) { k -= 1 }
            guard white(k) else { return nil }
            while white(k) { k -= 1 }
            guard digit(k) else { return nil }
            let end = k + 1
            while digit(k) { k -= 1 }
            return Int(text(k + 1..<end, of: data))
        }

        static func first(_ pattern: String, in s: String) -> String? {
            let re = try! NSRegularExpression(pattern: pattern)
            guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) else { return nil }
            return (s as NSString).substring(with: m.range(at: 1))
        }

        /// An object stream's objects, the ones not written outside one; `at`, where its keyword "stream" is.
        private mutating func unpack(_ dict: String, at: Int) {
            guard dict.range(of: "/FlateDecode") != nil, dict.range(of: "/DecodeParms") == nil,
                  let n = Self.first("/N\\s+(\\d+)", in: dict).flatMap({ Int($0) }),
                  let first = Self.first("/First\\s+(\\d+)", in: dict).flatMap({ Int($0) }) else { return }
            var from = at + 6
            if from < data.count, data[data.startIndex + from] == 13 { from += 1 }
            if from < data.count, data[data.startIndex + from] == 10 { from += 1 }
            guard let end = Self.find("endstream", in: data, from: from), end - from > 2 else { return }
            let packed = data.subdata(in: (from + 2)..<end)   // past zlib's two bytes: Foundation's.zlib is raw deflate
            guard let raw = try? (packed as NSData).decompressed(using: .zlib) as Data, first <= raw.count else { return }
            let pairs = Self.text(0..<first, of: raw).split(whereSeparator: { $0.isWhitespace }).compactMap { Int($0) }
            guard pairs.count >= 2 * n else { return }
            for k in 0..<n {
                let number = pairs[2 * k], off = first + pairs[2 * k + 1]
                let next = k + 1 < n ? first + pairs[2 * k + 3] : raw.count
                guard off <= next, next <= raw.count, !outside.contains(number), Self.widthsLike(off..<next, in: raw) else { continue }
                objects[number] = Self.text(off..<next, of: raw).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        /// The file with the objects given written again in an update appended to it.
        func appending(_ changed: [Int: String]) -> Data? {
            var out = data
            func add(_ s: String) { out.append(s.data(using: .isoLatin1)!) }
            add("\n")
            var offsets: [(Int, Int)] = []
            for (n, text) in changed.sorted(by: { $0.key < $1.key }) {
                offsets.append((n, out.count))
                add("\(n) 0 obj\n\(text)\nendobj\n")
            }
            var trailer = "/Root \(root) /Prev \(prev)"
            if let info { trailer += " /Info \(info)" }
            if let id { trailer += " /ID \(id)" }
            let xref = out.count
            if streamed {
                // CoreGraphics follows no table back to a cross-reference stream: the update's is a stream too
                let me = max(size, (changed.keys.max() ?? 0) + 1)
                offsets.append((me, xref))
                var rows = Data()
                for (_, at) in offsets { rows.append(1); for k in (0..<4).reversed() { rows.append(UInt8(truncatingIfNeeded: at >> (8 * k))) }; rows.append(contentsOf: [0, 0]) }
                let index = offsets.map { "\($0.0) 1" }.joined(separator: " ")
                add("\(me) 0 obj\n<< /Type /XRef /Size \(me + 1) /W [1 4 2] /Index [\(index)] \(trailer) /Length \(rows.count) >>\nstream\n")
                out.append(rows)
                add("\nendstream\nendobj\n")
            } else {
                add("xref\n")
                for (n, at) in offsets { add("\(n) 1\n" + String(format: "%010d 00000 n\r\n", at)) }
                add("trailer\n<< /Size \(max(size, (changed.keys.max() ?? 0) + 1)) \(trailer) >>\n")
            }
            add("startxref\n\(xref)\n%%EOF\n")
            return out
        }
    }
}

extension SpaceWidths.Key {
    /// The key of a font's dictionary as written in the file.
    init?(_ text: String, _ file: SpaceWidths.RawFile) {
        guard let base = SpaceWidths.RawFile.first("/BaseFont\\s*/([^\\s/<>\\[\\]()]+)", in: text),
              let first = SpaceWidths.RawFile.first("/FirstChar\\s+(\\d+)", in: text).flatMap({ Int($0) }), first <= 32 else { return nil }
        var array = SpaceWidths.RawFile.first("/Widths\\s*\\[([^\\]]*)\\]", in: text), ref: Int?
        if array == nil, let r = SpaceWidths.RawFile.first("/Widths\\s+(\\d+)\\s+\\d+\\s+R", in: text).flatMap({ Int($0) }),
           let a = file.objects[r], let open = a.firstIndex(of: "["), let close = a.lastIndex(of: "]") {
            array = String(a[a.index(after: open)..<close]); ref = r
        }
        guard let array else { return nil }
        let ns = array as NSString
        let all = SpaceWidths.number.matches(in: array, range: NSRange(location: 0, length: ns.length)).compactMap { Double(ns.substring(with: $0.range)) }
        guard 32 - first < all.count else { return nil }
        self.init(name: Self.decoded(base), firstChar: first, count: all.count, width32: Int(all[32 - first].rounded()), widthsObject: ref)
    }
    /// A name's #xx escapes undone, as CoreGraphics gives it.
    static func decoded(_ name: String) -> String {
        guard name.contains("#") else { return name }
        var bytes: [UInt8] = [], chars = Array(name.utf8), i = 0
        while i < chars.count {
            if chars[i] == 35, i + 2 < chars.count, let v = UInt8(String(bytes: chars[(i + 1)...(i + 2)], encoding: .ascii) ?? "", radix: 16) { bytes.append(v); i += 3 }
            else { bytes.append(chars[i]); i += 1 }
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}
