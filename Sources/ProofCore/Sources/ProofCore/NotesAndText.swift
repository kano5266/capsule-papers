// built into Proof on the Mac and on the iPad: AppKit's names, given their UIKit types on the iPad by Core/Platform.swift
import Foundation
import CoreText
import PDFKit
import SwiftUI
#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

// ---------- a sticky note, Proof's card at a fixed size on the page ----------

/// A card with a band across its top and two lines in the note's pen, filled with its colour: the symbol note.text's
/// proportions, measured at 200 points, ink 15 by 13.8 on the square of 20, the band a quarter of it, the lines'
/// middles at 47% and 69%. 16 points at its box's top left, growing with the page as in Preview and Zotero. PDFKit
/// saves this drawing as the note's picture, which Preview draws. The box is not the card's measure: PDFKit reads every
/// note back 24 points square, its top left kept. A note under another of the PDF's signs (Comment, Help, Key) is
/// PDFKit's to draw, in its box.
final class StickyNote: PDFAnnotation {
    static let size: CGFloat = 16   // on the page, in points
    private var card: Bool { iconType == .note }
    /// on its page: the card at its box's top left, or another sign's box
    var shown: CGRect {
        guard card else { return bounds }
        let s = min(Self.size, bounds.width, bounds.height)
        return CGRect(x: bounds.minX, y: bounds.maxY - s, width: s, height: s)
    }
    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        guard card else { super.draw(with: box, in: context); return }
        guard shouldDisplay else { return }
        let r = shown, k = r.width / 20, pen = Marks.tone(self).pen.cgColor
        context.saveGState()
        context.translateBy(x: r.minX, y: r.maxY); context.scaleBy(x: k, y: -k)   // note.text's square of 20, downward
        let sheet = CGPath(roundedRect: CGRect(x: 3.15, y: 3.75, width: 13.7, height: 12.5), cornerWidth: 2.3, cornerHeight: 2.3, transform: nil)
        context.setLineWidth(1.3); context.setLineCap(.round); context.setLineJoin(.round)
        context.setStrokeColor(pen); context.setFillColor(color.cgColor)
        context.addPath(sheet); context.drawPath(using: .fillStroke)
        context.saveGState(); context.addPath(sheet); context.clip()
        context.setFillColor(pen); context.fill(CGRect(x: 0, y: 0, width: 20, height: 6.76))   // the band
        context.restoreGState()
        context.move(to: CGPoint(x: 6.66, y: 9.55)); context.addLine(to: CGPoint(x: 13.27, y: 9.55))
        context.move(to: CGPoint(x: 6.66, y: 12.57)); context.addLine(to: CGPoint(x: 10.95, y: 12.57))
        context.strokePath()
        context.restoreGState()
    }
}

// ---------- typed text, drawn as its letters' outlines ----------

/// The one line rule for a text, on the page, in its editor and measured for its box: every line 1.2 times its size,
/// Helvetica's own line, the baseline where the capitals' middle is the line's middle. A font's own lines differ:
/// Hiragino and Klee carry a gap of half their size, all of it below the letters (150 at 100 points), and Chalkboard a
/// tall ascent (113 at 100); the capitals' and the kana's middles all lie 33 to 38 above the baseline, so one rule
/// centres every face.
public final class TextLines: NSObject, NSLayoutManagerDelegate {
    nonisolated(unsafe) public static let shared = TextLines()
    /// the baseline from the line's top
    public static func line(_ f: NSFont) -> (height: CGFloat, baseline: CGFloat) {
        let h = f.pointSize * 1.2
        return (h, h / 2 + f.capHeight / 2)
    }
    public func layoutManager(_ layoutManager: NSLayoutManager, shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
                       lineFragmentUsedRect: UnsafeMutablePointer<NSRect>, baselineOffset: UnsafeMutablePointer<CGFloat>,
                       in textContainer: NSTextContainer, forGlyphRange glyphRange: NSRange) -> Bool {
        guard let s = layoutManager.textStorage, s.length > 0 else { return false }
        let at = min(layoutManager.characterIndexForGlyph(at: glyphRange.location), s.length - 1)
        // the line's first letter's font: a fallback letter's is the same size, its capitals a few hundredths taller
        let l = Self.line(s.attribute(.font, at: at, effectiveRange: nil) as? NSFont ?? Drawn.font)
        lineFragmentRect.pointee.size.height = l.height
        lineFragmentUsedRect.pointee.size.height = l.height
        baselineOffset.pointee = l.baseline
        return true
    }
    public static func size(_ words: String, _ font: NSFont, width: CGFloat) -> CGSize {
        let storage = NSTextStorage(string: words, attributes: [.font: font])
        let layout = NSLayoutManager(), room = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        room.lineFragmentPadding = 0
        layout.delegate = shared
        layout.addTextContainer(room); storage.addLayoutManager(layout)
        layout.ensureLayout(for: room)
        return layout.usedRect(for: room).size
    }
}

/// Text typed on the page, drawn as its letters' outlines rather than by PDFKit in a font. PDFKit saves a text's
/// picture with its font embedded, and on macOS 27 writes that font's stream with no length, whatever the font (qpdf
/// "lacks /Length key", Poppler "Bad 'Length' attribute"). Drawn as outlines, the picture holds no font; the words stay
/// in the contents and the font in the appearance string, for a reader that draws them itself. Laid out as its editor
/// lays them out (TypedText, in Selected.swift): TextKit, 4 points in across and 3 down; Core Text spaces lines its own
/// way. PDFKit draws on a queue of its own as well as the main thread, and TextKit first started there deadlocks: its
/// start posts a notification the main thread must answer while it waits on that start. So TextKit is started once on
/// the main thread before a document is read (ProofAnnotations). A text with a fill or a border is left to PDFKit.
public final class PageText: PDFAnnotation {
    /// as Proof writes them: no fill, no border
    private var plain: Bool { color.cgColor.alpha == 0 && (border?.lineWidth ?? 0) == 0 }   // read back, a clear colour has no components: alphaComponent would fail
    public override func draw(with box: PDFDisplayBox, in context: CGContext) {
        guard plain else { super.draw(with: box, in: context); return }
        guard shouldDisplay, let words = contents, !words.isEmpty else { return }
        Self.draw(words, TextFace.drawn(self), alignment: alignment, width: bounds.width - 8, at: CGPoint(x: bounds.minX + 4, y: bounds.maxY - 3),
                  colour: (fontColor ?? .black).cgColor, in: context)
    }
    /// from a top left, y up; each letter in the font TextKit gave it (a face's partner for a letter its Latin font lacks)
    public static func draw(_ words: String, _ font: NSFont, alignment: NSTextAlignment = .left, width: CGFloat, at origin: CGPoint, colour: CGColor, in context: CGContext) {
        let style = NSMutableParagraphStyle(); style.alignment = alignment
        let storage = NSTextStorage(string: words, attributes: [.font: font, .paragraphStyle: style])
        let layout = NSLayoutManager(), room = NSTextContainer(size: NSSize(width: max(1, width), height: .greatestFiniteMagnitude))
        room.lineFragmentPadding = 0
        layout.delegate = TextLines.shared
        layout.addTextContainer(room); storage.addLayoutManager(layout)
        let plain = CGMutablePath(), thick = CGMutablePath()
        layout.enumerateLineFragments(forGlyphRange: layout.glyphRange(for: room)) { line, _, _, range, _ in
            for g in range.location..<NSMaxRange(range) where !layout.propertyForGlyph(at: g).contains(.null) {
                let at = layout.location(forGlyphAt: g)
                guard let f = storage.attribute(.font, at: layout.characterIndexForGlyph(at: g), effectiveRange: nil) as? NSFont,
                      let path = CTFontCreatePathForGlyph(f, layout.cgGlyph(at: g), nil) else { continue }
                let place = CGAffineTransform(translationX: origin.x + line.minX + at.x, y: origin.y - line.minY - at.y)
                (TextFace.thickened(f) ? thick : plain).addPath(path, transform: place)
            }
        }
        context.saveGState()
        context.setFillColor(colour)
        context.addPath(plain); context.fillPath()
        if !thick.isEmpty {
            context.setStrokeColor(colour); context.setLineWidth(font.pointSize * TextFace.thickening); context.setLineJoin(.round)
            context.addPath(thick); context.drawPath(using: .fillStroke)
        }
        context.restoreGState()
    }
}

extension PageText {
    /// PDFKit writes a text's font and colour (the appearance string, /DA) as a name, its spaces escaped twice, where
    /// the standard wants a string, and reading the file again drops the entry: every text comes back black at 12
    /// points. Core Graphics' parser keeps the entry, so it is read there, a text matched by its box. A system font
    /// named there, which no other reader has, comes back as Helvetica.
    public static func readStyles(_ doc: PDFDocument, from url: URL) {
        readStyles(doc, file: { CGPDFDocument(url as CFURL) })
    }
    /// as the iPad's document hands them
    public static func readStyles(_ doc: PDFDocument, data: Data) {
        readStyles(doc, file: { CGDataProvider(data: data as CFData).flatMap(CGPDFDocument.init) })
    }
    /* the file's texts found first, and PDFKit's annotations read only on their pages: reading every page's held the
       main thread as a paper opened in a tab */
    private static func readStyles(_ doc: PDFDocument, file parse: () -> CGPDFDocument?) {
        guard let file = parse() else { return }
        for i in 0..<min(doc.pageCount, file.numberOfPages) {
            var annots: CGPDFArrayRef?
            guard let page = file.page(at: i + 1)?.dictionary, CGPDFDictionaryGetArray(page, "Annots", &annots), let annots else { continue }
            var styles: [(box: CGRect, font: NSFont, color: NSColor?)] = []
            for j in 0..<CGPDFArrayGetCount(annots) {
                var d: CGPDFDictionaryRef?, sub: UnsafePointer<CChar>?, r: CGPDFArrayRef?
                guard CGPDFArrayGetDictionary(annots, j, &d), let d, CGPDFDictionaryGetName(d, "Subtype", &sub), let sub, String(cString: sub) == "FreeText",
                      CGPDFDictionaryGetArray(d, "Rect", &r), let r, CGPDFArrayGetCount(r) == 4, let style = appearance(d) else { continue }
                var n = [CGPDFReal](repeating: 0, count: 4)
                for k in 0..<4 { CGPDFArrayGetNumber(r, k, &n[k]) }
                styles.append((CGRect(x: min(n[0], n[2]), y: min(n[1], n[3]), width: abs(n[2] - n[0]), height: abs(n[3] - n[1])), style.font, style.color))
            }
            guard !styles.isEmpty, let mine = doc.page(at: i)?.annotations.compactMap({ $0 as? PageText }), !mine.isEmpty else { continue }
            for s in styles {
                for a in mine where abs(a.bounds.minX - s.box.minX) < 0.01 && abs(a.bounds.minY - s.box.minY) < 0.01 && abs(a.bounds.width - s.box.width) < 0.01 {
                    a.font = s.font; if let c = s.color { a.fontColor = c }
                }
            }
        }
    }
    /// ("/Helvetica 12 Tf 0.5 0.15 0.78 rg"), from a string or from the name PDFKit writes in its place
    private static func appearance(_ d: CGPDFDictionaryRef) -> (font: NSFont, color: NSColor?)? {
        var str: CGPDFStringRef?, name: UnsafePointer<CChar>?
        var da: String
        if CGPDFDictionaryGetString(d, "DA", &str), let str, let t = CGPDFStringCopyTextString(str) { da = t as String }
        else if CGPDFDictionaryGetName(d, "DA", &name), let name { da = String(cString: name) }
        else { return nil }
        for _ in 0..<2 where da.contains("#") { da = unescape(da) }   // PDFKit's #2320: a space escaped twice
        let w = da.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let tf = w.firstIndex(of: "Tf"), tf >= 2, let size = Double(w[tf - 1]), size > 0 else { return nil }
        let face = w[tf - 2].hasPrefix("/") ? String(w[tf - 2].dropFirst()) : w[tf - 2]
        let font = (face.hasPrefix(".") ? nil : NSFont(name: face, size: size)) ?? Drawn.font.withSize(size)
        func nums(before i: Int, _ k: Int) -> [CGFloat]? { guard i >= k else { return nil }; let v = w[(i - k)..<i].compactMap(Double.init); return v.count == k ? v.map { CGFloat($0) } : nil }
        var color: NSColor?
        // in Generic RGB, the space PDFKit writes a colour in (the yellow pen, sRGB 0.85 0.62 0, written 0.810 0.556 0.027)
        if let i = w.firstIndex(of: "rg"), let c = nums(before: i, 3) { color = NSColor(colorSpace: .genericRGB, components: [c[0], c[1], c[2], 1], count: 4) }
        else if let i = w.firstIndex(of: "g"), let c = nums(before: i, 1) { color = NSColor(white: c[0], alpha: 1) }
        else if let i = w.firstIndex(of: "k"), let c = nums(before: i, 4) { color = NSColor(deviceCyan: c[0], magenta: c[1], yellow: c[2], black: c[3], alpha: 1) }
        return (font, color)
    }
    private static func unescape(_ s: String) -> String {
        var out = [UInt8](), b = Array(s.utf8), i = 0
        while i < b.count {
            if b[i] == UInt8(ascii: "#"), i + 2 < b.count, let v = UInt8(String(bytes: b[(i + 1)...(i + 2)], encoding: .ascii) ?? "", radix: 16) { out.append(v); i += 3 }
            else { out.append(b[i]); i += 1 }
        }
        return String(decoding: out, as: UTF8.self)
    }
}

/// the file's annotations and those made after
public final class ProofAnnotations: NSObject, PDFDocumentDelegate {
    public static let shared = ProofAnnotations()
    /// made on the main thread as the first document is read: TextKit started there, before PDFKit draws a PageText on
    /// its own queue (PageText)
    private override init() {
        let text = NSTextStorage(string: " "), layout = NSLayoutManager(), room = NSTextContainer()
        layout.addTextContainer(room); text.addLayoutManager(layout); layout.ensureLayout(for: room)
        super.init()
    }
    public func `class`(forAnnotationType type: String) -> AnyClass {
        switch type {
        case "Text", "/Text": StickyNote.self
        case "FreeText", "/FreeText": PageText.self
        case "Square", "/Square", "Circle", "/Circle", "Line", "/Line": ProofShape.self
        default: PDFAnnotation.self
        }
    }
}
