// A font whose /Widths gives code 32 a filler width it never draws with: PDFKit reads a word break where the gap
// between two glyphs is at least about half that width (measured: Libertine's gaps of 0.25 em all kept with code 32 at
// 450 or less, all lost at 600 or more), so with Acrobat Distiller's filler of 500, twice Libertine's space, the words
// of a line run together. PDFKit is handed the file with that one width set to the font program's own space, as an
// update appended to its bytes: nothing drawn moves, since the font never shows code 32, and the file on disk is not
// touched by reading it.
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
    static func corrected(_ data: Data, _ known: [Key: Int]?) -> Data? {
        guard let provider = CGDataProvider(data: data as CFData), let cg = CGPDFDocument(provider), !cg.isEncrypted else { return nil }
        let found = known ?? faults(in: cg)
        guard !found.isEmpty, let file = RawFile(data) else { return nil }
        var changed: [Int: String] = [:]
        for (number, text) in file.objects where text.contains("/BaseFont") && text.contains("/Widths") {
            guard let key = Key(text, file), let fix = found[key] else { continue }
            if let m = widthsInline.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) {
                guard let array = replacing(32 - key.firstChar, in: (text as NSString).substring(with: m.range(at: 1)), by: fix) else { continue }
                changed[number] = (text as NSString).replacingCharacters(in: m.range(at: 1), with: array)
            } else if let ref = key.widthsObject, let array = file.objects[ref], let made = replacing(32 - key.firstChar, in: array, by: fix) {
                changed[ref] = made
            }
        }
        guard !changed.isEmpty, let out = file.appending(changed),
              let p = CGDataProvider(data: out as CFData), let back = CGPDFDocument(p),
              readsBack(back, cg, found) else { return nil }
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

    /// The faulty fonts, each with its program's space in thousandths of the type's size. A font alike in its key to
    /// one that draws code 32 is left alone.
    static func faults(in doc: CGPDFDocument) -> [Key: Int] {
        // the pages' own fonts, a figure's form's left out: resolving every image and form to find its fonts took 50 ms
        // on a paper of 29 pages (Kubota 2024), its pages' fonts alone 2
        var fonts: [CGPDFDictionaryRef: (Key, Int?)] = [:]
        guard doc.numberOfPages > 0 else { return [:] }
        for i in 1...doc.numberOfPages {
            guard let page = doc.page(at: i)?.dictionary else { continue }
            var r: CGPDFDictionaryRef?, f: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(page, "Resources", &r), let r, CGPDFDictionaryGetDictionary(r, "Font", &f), let f else { continue }
            CGPDFDictionaryApplyBlock(f, { _, obj, _ in
                var d: CGPDFDictionaryRef?
                if CGPDFObjectGetValue(obj, .dictionary, &d), let d, fonts[d] == nil, let key = key(of: d) { fonts[d] = (key, space(of: d, key)) }
                return true
            }, nil)
        }
        var faulty = fonts.filter { $0.value.1 != nil }
        guard !faulty.isEmpty else { return [:] }
        let drawing = Usage(Set(faulty.keys))
        for i in 1...doc.numberOfPages { if let page = doc.page(at: i) { drawing.scan(page) } }
        faulty = faulty.filter { !drawing.drawn.contains($0.key) }
        let refused = Set(fonts.filter { faulty[$0.key] == nil }.map(\.value.0))
        var out: [Key: Int] = [:]
        for (_, (key, space)) in faulty where !refused.contains(key) { out[key] = space }
        return out
    }

    static func key(of d: CGPDFDictionaryRef) -> Key? {
        guard let sub = name(d, "Subtype"), ["Type1", "MMType1", "TrueType"].contains(sub), let base = name(d, "BaseFont") else { return nil }
        var first: CGPDFInteger = 0, w: CGPDFArrayRef?
        guard CGPDFDictionaryGetInteger(d, "FirstChar", &first), first <= 32,
              CGPDFDictionaryGetArray(d, "Widths", &w), let w, 32 - first < CGPDFArrayGetCount(w) else { return nil }
        var v: CGPDFReal = 0
        guard CGPDFArrayGetNumber(w, 32 - first, &v), v > 0 else { return nil }
        // a font with fewer than 20 widths besides code 32's filler sets no words: the faulty text fonts measured had
        // 46 to 122, the faulty math and ornament fonts 3 to 17, and correcting MSBM10's put a space in a formula
        var others = 0
        for j in 0..<CGPDFArrayGetCount(w) { var x: CGPDFReal = 0; if CGPDFArrayGetNumber(w, j, &x), x != v { others += 1 } }
        guard others >= 20 else { return nil }
        return Key(name: base, firstChar: first, count: CGPDFArrayGetCount(w), width32: Int(v.rounded()))
    }
    /// The program's space, when code 32 is the space and its width is half again the program's or more.
    static func space(of d: CGPDFDictionaryRef, _ key: Key) -> Int? {
        var enc: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(d, "Encoding", &enc), let enc, let named = differences(enc)[32], named != "space" { return nil }
        var fd: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(d, "FontDescriptor", &fd), let fd else { return nil }
        // a Type 1 program (FontFile) gives CoreGraphics no advances
        for file in ["FontFile3", "FontFile2"] {
            var s: CGPDFStreamRef?
            guard CGPDFDictionaryGetStream(fd, file, &s), let s else { continue }
            var format = CGPDFDataFormat.raw
            guard let bytes = CGPDFStreamCopyData(s, &format), let p = CGDataProvider(data: bytes), let font = CGFont(p) else { return nil }
            var g = font.getGlyphWithGlyphName(name: "space" as CFString)
            guard g != 0, font.unitsPerEm > 0 else { return nil }
            var advance: Int32 = 0
            guard font.getGlyphAdvances(glyphs: &g, count: 1, advances: &advance), advance > 0 else { return nil }
            let space = Int((CGFloat(advance) * 1000 / CGFloat(font.unitsPerEm)).rounded())
            return key.width32 * 2 >= space * 3 ? space : nil
        }
        return nil
    }
    static func differences(_ enc: CGPDFDictionaryRef) -> [Int: String] {
        var a: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(enc, "Differences", &a), let a else { return [:] }
        var out: [Int: String] = [:], code = 0
        for i in 0..<CGPDFArrayGetCount(a) {
            var n: CGPDFInteger = 0, s: UnsafePointer<CChar>?
            if CGPDFArrayGetInteger(a, i, &n) { code = n }
            else if CGPDFArrayGetName(a, i, &s), let s { out[code] = String(cString: s); code += 1 }
        }
        return out
    }
    static func name(_ d: CGPDFDictionaryRef, _ k: String) -> String? {
        var s: UnsafePointer<CChar>?
        return CGPDFDictionaryGetName(d, k, &s) ? s.map { String(cString: $0) } : nil
    }

    /// Which of the fonts draw code 32 somewhere on the pages or in their forms.
    final class Usage {
        let watched: Set<CGPDFDictionaryRef>
        var drawn = Set<CGPDFDictionaryRef>(), current: CGPDFDictionaryRef?, saved: [CGPDFDictionaryRef?] = [], depth = 0
        init(_ w: Set<CGPDFDictionaryRef>) { watched = w }
        func scan(_ page: CGPDFPage) { let cs = CGPDFContentStreamCreateWithPage(page); run(cs); CGPDFContentStreamRelease(cs) }
        func run(_ cs: CGPDFContentStreamRef) {
            guard depth < 8 else { return }
            depth += 1
            let s = CGPDFScannerCreate(cs, Self.table, Unmanaged.passUnretained(self).toOpaque())
            CGPDFScannerScan(s); CGPDFScannerRelease(s)
            depth -= 1
        }
        func show(_ str: CGPDFStringRef) {
            guard let f = current, watched.contains(f), !drawn.contains(f), let p = CGPDFStringGetBytePtr(str) else { return }
            if UnsafeBufferPointer(start: p, count: CGPDFStringGetLength(str)).contains(32) { drawn.insert(f) }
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
                for k in 0..<CGPDFArrayGetCount(a) { var str: CGPDFStringRef?; if CGPDFArrayGetString(a, k, &str), let str { me(i).show(str) } }
            }
            on("Do") { s, i in
                let cs = CGPDFScannerGetContentStream(s)
                var n: UnsafePointer<CChar>?, st: CGPDFStreamRef?
                guard CGPDFScannerPopName(s, &n), let n, let obj = CGPDFContentStreamGetResource(cs, "XObject", n),
                      CGPDFObjectGetValue(obj, .stream, &st), let st, let d = CGPDFStreamGetDictionary(st),
                      SpaceWidths.name(d, "Subtype") == "Form" else { return }
                var res: CGPDFDictionaryRef?
                CGPDFDictionaryGetDictionary(d, "Resources", &res)
                let inner = CGPDFContentStreamCreateWithStream(st, res ?? d, cs)
                let h = me(i), font = h.current
                h.run(inner)
                h.current = font
                CGPDFContentStreamRelease(inner)
            }
            return t
        }()
    }

    /// Whether the corrected file reads as the original but for the corrected widths: every font's widths the same,
    /// code 32's in the faulty ones the program's space.
    static func readsBack(_ back: CGPDFDocument, _ original: CGPDFDocument, _ found: [Key: Int]) -> Bool {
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
                    guard j == 32 - Int(wa[0]) + 1, found.values.contains(Int(wb[j])) else { return false }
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

    /// The file's objects by number, those in object streams too (one written outside a stream taken first), and what
    /// its last trailer says.
    struct RawFile {
        let data: Data
        var objects: [Int: String] = [:]
        var size = 0, prev = 0, root = "", info: String?, id: String?, streamed = false

        init?(_ data: Data) {
            self.data = data
            guard let text = String(data: data, encoding: .isoLatin1) else { return nil }
            let ns = text as NSString
            let head = try! NSRegularExpression(pattern: "(?<![0-9])(\\d+)\\s+(\\d+)\\s+obj\\b")
            var streams: [(dict: String, at: Int)] = []
            for m in head.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let start = m.range.upperBound
                let end = ns.range(of: "endobj", range: NSRange(location: start, length: ns.length - start))
                guard end.location != NSNotFound, let n = Int(ns.substring(with: m.range(at: 1))) else { continue }
                var body = ns.substring(with: NSRange(location: start, length: end.location - start))
                if let s = body.range(of: "stream") {
                    let dict = String(body[..<s.lowerBound])
                    if dict.range(of: "/Type\\s*/ObjStm", options: .regularExpression) != nil { streams.append((dict, start + dict.utf16.count)) }
                    body = dict
                }
                objects[n] = body.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            for s in streams { unpack(s.dict, at: s.at, in: ns) }
            guard let sx = ns.range(of: "startxref", options: .backwards).nilIfAbsent,
                  let at = Int(ns.substring(from: sx.upperBound).trimmingCharacters(in: .whitespacesAndNewlines).prefix { $0.isNumber }),
                  at < ns.length else { return nil }
            prev = at
            let rest = ns.substring(from: at)
            let trailer: String
            if rest.hasPrefix("xref") {
                guard let t = rest.range(of: "trailer") else { return nil }
                trailer = String(rest[t.upperBound...].prefix(4000))
            } else {
                guard let s = rest.range(of: "stream") else { return nil }
                trailer = String(rest[..<s.lowerBound])
                streamed = true
            }
            guard trailer.range(of: "/Encrypt") == nil,
                  let size = Self.first("/Size\\s+(\\d+)", in: trailer).flatMap({ Int($0) }),
                  let root = Self.first("/Root\\s+(\\d+\\s+\\d+\\s+R)", in: trailer) else { return nil }
            self.size = size; self.root = root
            info = Self.first("/Info\\s+(\\d+\\s+\\d+\\s+R)", in: trailer)
            id = Self.first("/ID\\s*(\\[[^\\]]*\\])", in: trailer)
        }

        static func first(_ pattern: String, in s: String) -> String? {
            let re = try! NSRegularExpression(pattern: pattern)
            guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) else { return nil }
            return (s as NSString).substring(with: m.range(at: 1))
        }

        /// An object stream's objects, the ones not written outside one.
        private mutating func unpack(_ dict: String, at: Int, in ns: NSString) {
            guard dict.range(of: "/FlateDecode") != nil, dict.range(of: "/DecodeParms") == nil,
                  let n = Self.first("/N\\s+(\\d+)", in: dict).flatMap({ Int($0) }),
                  let first = Self.first("/First\\s+(\\d+)", in: dict).flatMap({ Int($0) }) else { return }
            var from = at + 6
            if from < ns.length, ns.character(at: from) == 13 { from += 1 }
            if from < ns.length, ns.character(at: from) == 10 { from += 1 }
            let end = ns.range(of: "endstream", range: NSRange(location: from, length: ns.length - from))
            guard end.location != NSNotFound, end.location - from > 2 else { return }
            let packed = data.subdata(in: (from + 2)..<end.location)   // past zlib's two bytes: Foundation's.zlib is raw deflate
            guard let raw = try? (packed as NSData).decompressed(using: .zlib) as Data,
                  let text = String(data: raw, encoding: .isoLatin1), first <= (text as NSString).length else { return }
            let t = text as NSString
            let pairs = t.substring(to: first).split(whereSeparator: { $0.isWhitespace }).compactMap { Int($0) }
            guard pairs.count >= 2 * n else { return }
            for k in 0..<n {
                let number = pairs[2 * k], off = first + pairs[2 * k + 1]
                let next = k + 1 < n ? first + pairs[2 * k + 3] : t.length
                guard off <= next, next <= t.length, objects[number] == nil else { continue }
                objects[number] = t.substring(with: NSRange(location: off, length: next - off)).trimmingCharacters(in: .whitespacesAndNewlines)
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

private extension NSRange {
    var nilIfAbsent: NSRange? { location == NSNotFound ? nil : self }
}
