// a font giving code 32 a width it never draws with, wider than twice the page's word gaps: PDFKit runs the words
// together, SpaceWidths.corrected gives code 32 a quarter em
import Foundation
import PDFKit
import Testing
@testable import CommonPDF

@Suite struct SpaceWidthsTests {
    static let words = ["Fairness", "through", "awareness", "in", "machine", "learning"]

    @Test func fillerWidthRunsWordsTogetherAndIsCorrected() throws {
        // tools/proof-spaces.sh opens this paper in Proof's trial
        if let out = ProcessInfo.processInfo.environment["SPACES_FIXTURE"] { try Self.paper(width32: 500, streamed: true).write(to: URL(fileURLWithPath: out)) }
        // tools/quotes.sh checks a section label against this heading
        if let out = ProcessInfo.processInfo.environment["SPACES_HEADING_FIXTURE"] {
            try Self.paper(width32: 500, streamed: false, words: ["1", "Fairness", "through", "awareness"]).write(to: URL(fileURLWithPath: out))
        }
        for streamed in [false, true] {
            let pdf = try Self.paper(width32: 500, streamed: streamed)
            #expect(text(pdf).contains("Fairnessthroughawareness"))
            let fixed = try #require(SpaceWidths.corrected(pdf))
            #expect(fixed.prefix(pdf.count) == pdf)   // an update appended, the file's own bytes kept
            #expect(text(fixed).contains(Self.words.joined(separator: " ")))
            let doc = try #require(SpaceWidths.document(data: pdf, url: URL(fileURLWithPath: "/tmp/paper.pdf")))
            #expect(doc.documentURL?.path == "/tmp/paper.pdf")
        }
    }

    @Test func codeNamingAnotherGlyphIsCorrected() throws {
        // T1 encoding's visible space at code 32 (Ma 2026's TeX Gyre Termes), never drawn
        let pdf = try Self.paper(width32: 500, streamed: false, named32: "visiblespace")
        #expect(text(pdf).contains("Fairnessthroughawareness"))
        #expect(text(try #require(SpaceWidths.corrected(pdf))).contains(Self.words.joined(separator: " ")))
    }

    @Test func otherFontsAreLeftAlone() throws {
        // word gaps wider than half of code 32's width: PDFKit reads them already
        #expect(SpaceWidths.corrected(try Self.paper(width32: 500, streamed: false, gap: 300)) == nil)
        // the program's own space: nothing to correct
        #expect(SpaceWidths.corrected(try Self.paper(width32: 278, streamed: false)) == nil)
        // code 32 drawn: its width moves what is drawn
        #expect(SpaceWidths.corrected(try Self.paper(width32: 500, streamed: false, drawsSpace: true)) == nil)
        let plain = try Self.paper(width32: 278, streamed: false)
        #expect(!(SpaceWidths.document(data: plain) is SpaceWidths.FileDocument))
    }

    func text(_ data: Data) -> String { PDFDocument(data: data)?.page(at: 0)?.string ?? "" }

    /// One page of the words in Arial, embedded whole as a TrueType simple font, its word gaps `gap` thousandths of an
    /// em: 240 is under half of 500, over half of 278. `streamed`: the font's dictionary in an object stream, the
    /// file's cross-references a stream, as pikepdf writes (Gumucio & Zhang 2026). `named32`: the glyph the encoding
    /// gives code 32.
    static func paper(width32: Int, streamed: Bool, drawsSpace: Bool = false, gap: Int = 240, named32: String? = nil,
                      words: [String] = Self.words) throws -> Data {
        let program = try Data(contentsOf: URL(fileURLWithPath: "/System/Library/Fonts/Supplemental/Arial.ttf"))
        let font = try #require(CGFont(CGDataProvider(data: program as CFData)!))
        let widths = (32...126).map { c -> Int in
            if c == 32 { return width32 }
            var g = font.getGlyphWithGlyphName(name: (Self.glyphNames[c] ?? "") as CFString), a: Int32 = 0
            font.getGlyphAdvances(glyphs: &g, count: 1, advances: &a)
            return Int(a) * 1000 / Int(font.unitsPerEm)
        }
        let line = words.map { "(\($0))" }.joined(separator: " -\(gap) ")
        let content = "BT /F1 14 Tf 72 700 Td [\(line)] TJ\(drawsSpace ? " 0 -20 Td (a b) Tj" : "") ET"
        let fontDict = "<< /Type /Font /Subtype /TrueType /BaseFont /Arial /FirstChar 32 /LastChar 126 /Widths [\(widths.map(String.init).joined(separator: " "))] /Encoding \(named32.map { "<< /BaseEncoding /WinAnsiEncoding /Differences [32 /\($0)] >>" } ?? "/WinAnsiEncoding") /FontDescriptor 6 0 R >>"
        let objects: [Int: (head: String, stream: Data?)] = [
            1: ("<< /Type /Catalog /Pages 2 0 R >>", nil),
            2: ("<< /Type /Pages /Kids [3 0 R] /Count 1 >>", nil),
            3: ("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>", nil),
            4: ("<< /Length \(content.utf8.count) >>", Data(content.utf8)),
            6: ("<< /Type /FontDescriptor /FontName /Arial /Flags 32 /FontBBox [-665 -325 2000 1006] /ItalicAngle 0 /Ascent 905 /Descent -212 /CapHeight 716 /StemV 80 /FontFile2 7 0 R >>", nil),
            7: ("<< /Length \(program.count) /Length1 \(program.count) >>", program),
        ]
        var out = Data("%PDF-1.5\n%\u{e2}\u{e3}\u{cf}\u{d3}\n".utf8), at: [Int: Int] = [:]
        func add(_ s: String) { out.append(Data(s.utf8)) }
        for (n, o) in objects.sorted(by: { $0.key < $1.key }) {
            at[n] = out.count
            add("\(n) 0 obj\n\(o.head)\n")
            if let s = o.stream { add("stream\n"); out.append(s); add("\nendstream\n") }
            add("endobj\n")
        }
        if !streamed {
            at[5] = out.count
            add("5 0 obj\n\(fontDict)\nendobj\n")
            let xref = out.count
            add("xref\n0 8\n0000000000 65535 f \n")
            for n in 1...7 { add(String(format: "%010d 00000 n \n", at[n]!)) }
            add("trailer\n<< /Size 8 /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n")
            return out
        }
        // object 8 holds object 5; object 9 is the cross-reference stream
        let packedText = "5 0 " + fontDict
        let packed = try zlib(Data(packedText.utf8))
        at[8] = out.count
        add("8 0 obj\n<< /Type /ObjStm /N 1 /First 4 /Filter /FlateDecode /Length \(packed.count) >>\nstream\n")
        out.append(packed)
        add("\nendstream\nendobj\n")
        let xref = out.count
        var rows = Data()
        func row(_ type: UInt8, _ a: Int, _ b: Int) { rows.append(type); for k in (0..<4).reversed() { rows.append(UInt8(truncatingIfNeeded: a >> (8 * k))) }; rows.append(contentsOf: [UInt8(b >> 8), UInt8(b & 255)]) }
        row(0, 0, 65535)
        for n in 1...9 {
            if n == 5 { row(2, 8, 0) } else if n == 9 { row(1, xref, 0) } else { row(1, at[n]!, 0) }
        }
        add("9 0 obj\n<< /Type /XRef /Size 10 /W [1 4 2] /Root 1 0 R /Length \(rows.count) >>\nstream\n")
        out.append(rows)
        add("\nendstream\nendobj\nstartxref\n\(xref)\n%%EOF\n")
        return out
    }

    /// zlib's format, as FlateDecode reads it: Foundation's.zlib is the bare deflate.
    static func zlib(_ data: Data) throws -> Data {
        let deflated = try (data as NSData).compressed(using: .zlib) as Data
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in data { a = (a + UInt32(byte)) % 65521; b = (b + a) % 65521 }
        let sum = b << 16 | a
        return Data([0x78, 0x9C]) + deflated + Data([UInt8(sum >> 24), UInt8(sum >> 16 & 255), UInt8(sum >> 8 & 255), UInt8(sum & 255)])
    }

    /// WinAnsi's names for the printable ASCII codes.
    static let glyphNames: [Int: String] = {
        let names = ["space", "exclam", "quotedbl", "numbersign", "dollar", "percent", "ampersand", "quotesingle", "parenleft",
                     "parenright", "asterisk", "plus", "comma", "hyphen", "period", "slash", "zero", "one", "two", "three", "four",
                     "five", "six", "seven", "eight", "nine", "colon", "semicolon", "less", "equal", "greater", "question", "at"]
            + (65...90).map { String(UnicodeScalar($0)!) }
            + ["bracketleft", "backslash", "bracketright", "asciicircum", "underscore", "grave"]
            + (97...122).map { String(UnicodeScalar($0)!) }
            + ["braceleft", "bar", "braceright", "asciitilde"]
        return Dictionary(uniqueKeysWithValues: names.enumerated().map { (32 + $0.offset, $0.element) })
    }()
}
