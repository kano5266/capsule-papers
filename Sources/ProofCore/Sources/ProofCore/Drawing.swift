// what the tools make (Tools.swift has the tools); built into Proof on the Mac and on the iPad: AppKit's names, given
// their UIKit types on the iPad by Core/Platform.swift
import Foundation
import CoreText
import PDFKit
import SwiftUI
#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

import NaturalLanguage

/// each a standard annotation (Square, Circle, Line, a Line with an arrow at its end), so Preview and other readers show them
public enum ShapeKind: String, CaseIterable, Identifiable {
    case rectangle, oval, arrow, line
    public var id: String { rawValue }
    public var symbol: String {
        switch self { case .rectangle: return "rectangle"; case .oval: return "oval"; case .arrow: return "arrow.up.right"; case .line: return "line.diagonal" }
    }
    public var title: LocalizedStringResource {
        switch self {
        case .rectangle: return LocalizedStringResource("Rectangle", comment: "A shape the Shape tool draws")
        case .oval: return LocalizedStringResource("Oval", comment: "A shape the Shape tool draws")
        case .arrow: return LocalizedStringResource("Arrow", comment: "A shape the Shape tool draws")
        case .line: return LocalizedStringResource("Line", comment: "A shape the Shape tool draws")
        }
    }
    /// an inside to tint
    public var fills: Bool { self == .rectangle || self == .oval }
}

/// Saved as ink, so every reader draws it from its strokes and Zotero brings it in as a drawing. Which symbol it is is
/// written in the annotation's name (/NM, "proof-symbol-question-…"), a standard entry other apps keep and ignore.
public enum SymbolKind: String, CaseIterable, Identifiable {
    case question, important, check, cross, star
    public var id: String { rawValue }
    /// on the rail (none restricted)
    public var symbol: String {
        switch self { case .question: return "questionmark"; case .important: return "exclamationmark"; case .check: return "checkmark"; case .cross: return "xmark"; case .star: return "star" }
    }
    public var title: LocalizedStringResource {
        switch self {
        case .question: return LocalizedStringResource("Question Mark", comment: "A symbol the Symbol tool places")
        case .important: return LocalizedStringResource("Exclamation Mark", comment: "A symbol the Symbol tool places")
        case .check: return LocalizedStringResource("Check Mark", comment: "A symbol the Symbol tool places")
        case .cross: return LocalizedStringResource("Cross", comment: "A symbol the Symbol tool places")
        case .star: return LocalizedStringResource("proof.symbol.star", defaultValue: "Star", comment: "A symbol the Symbol tool places")   // "Star" is also a verb
        }
    }
    /// in a 20-unit box, y down; one point, a dot
    var strokes: [[CGPoint]] {
        func arc(_ c: CGPoint, _ r: CGFloat, _ a0: CGFloat, _ a1: CGFloat, _ n: Int = 14) -> [CGPoint] {
            (0...n).map { i in let a = a0 + (a1 - a0) * CGFloat(i) / CGFloat(n); return CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a)) }
        }
        switch self {
        case .question: return [arc(CGPoint(x: 10, y: 7.2), 3.9, .pi * 1.05, .pi * 2.25) + [CGPoint(x: 10, y: 11.2), CGPoint(x: 10, y: 12.6)], [CGPoint(x: 10, y: 16.4)]]
        case .important: return [[CGPoint(x: 10, y: 3.6), CGPoint(x: 10, y: 12.6)], [CGPoint(x: 10, y: 16.4)]]
        case .check: return [[CGPoint(x: 4.4, y: 10.6), CGPoint(x: 8.4, y: 14.6), CGPoint(x: 15.8, y: 5.4)]]
        case .cross: return [[CGPoint(x: 5.2, y: 5.2), CGPoint(x: 14.8, y: 14.8)], [CGPoint(x: 14.8, y: 5.2), CGPoint(x: 5.2, y: 14.8)]]
        case .star:
            let c = CGPoint(x: 10, y: 10.6)
            let p = (0..<10).map { i -> CGPoint in let a = -CGFloat.pi / 2 + CGFloat(i) * .pi / 5, r: CGFloat = i % 2 == 0 ? 7 : 2.9; return CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a)) }
            return [p + [p[0]]]
        }
    }
    static let prefix = "proof-symbol-"
    /// a drawing of the pen's, or another app's, none
    public static func of(_ a: PDFAnnotation) -> SymbolKind? {
        guard a.type == "Ink", let n = a.value(forAnnotationKey: .name) as? String, n.hasPrefix(prefix) else { return nil }
        return SymbolKind(rawValue: String(n.dropFirst(prefix.count).prefix { $0 != "-" }))
    }
}

/// Fonts that come with macOS, so Proof carries none. A text is saved as its letters' outlines, so other readers show
/// the face whatever fonts they have; its PostScript name is kept in the text's appearance string
/// (PageText.readStyles).
public enum TextFace: String, CaseIterable, Identifiable {
    case plain, rounded, handwritten
    public var id: String { rawValue }
    public var title: LocalizedStringResource {
        switch self {
        case .plain: return LocalizedStringResource("proof.face.plain", defaultValue: "Plain", comment: "A text's face: Helvetica")   // "Plain" is also the vim app's name
        case .rounded: return LocalizedStringResource("Rounded", comment: "A text's face: a rounded font")
        case .handwritten: return LocalizedStringResource("Handwritten", comment: "A text's face: a font like handwriting")
        }
    }
    /// its Latin font's PostScript name, the one written in the text's appearance string
    var name: String {
        switch self { case .plain: return "Helvetica"; case .rounded: return "HiraMaruProN-W4"; case .handwritten: return "ChalkboardSE-Regular" }
    }
    /// for Japanese or Chinese words, as Word keeps a Latin and an Asian font: the same characters are drawn apart in
    /// Japan and China. Hiragino Maru has Japanese of its own; Klee is macOS's one Japanese handwriting face.
    func partner(_ lang: TextLang) -> String? {
        switch (self, lang) {
        case (_, .latin): return nil
        case (.plain, .japanese): return "HiraginoSans-W3"
        case (.plain, .simplified): return "PingFangSC-Regular"
        case (.plain, .traditional): return "PingFangTC-Regular"
        case (.rounded, .japanese): return nil
        case (.rounded, .simplified): return "STYuanti-SC-Regular"
        case (.rounded, .traditional): return "STYuanti-TC-Regular"
        case (.handwritten, .japanese): return "Klee-Demibold"
        case (.handwritten, .simplified): return "HannotateSC-W5"
        case (.handwritten, .traditional): return "HannotateTC-W5"
        }
    }
    /// its Latin font, then its partner for the letters it lacks, then the other language's partner, so a Chinese
    /// character in a Japanese note (设) or a Japanese one in a Chinese note (図) stays in the face. A font macOS keeps
    /// for download (Klee, Yuanti, Hannotate) is asked for, the system's font standing in meanwhile.
    public func font(_ size: CGFloat, _ lang: TextLang = .latin) -> NSFont {
        guard let f = NSFont(name: name, size: size) else { return .systemFont(ofSize: size) }
        guard lang != .latin else { return f }
        let names = [partner(lang), partner(lang == .japanese ? .simplified : .japanese)].compactMap { $0 }
        guard !names.isEmpty else { return f }
        names.forEach(FontFetch.ensure)
        let cascaded: NSFont? = NSFont(descriptor: f.fontDescriptor.addingAttributes([.cascadeList: names.map { NSFontDescriptor(name: $0, size: size) }]), size: size)   // optional on the Mac alone
        return cascaded ?? f
    }
    /// another app's font is none of them
    public static func of(_ f: NSFont?) -> TextFace? { allCases.first { $0.name == f?.fontName } }
    /// drawn, typed and measured in; made afresh at the size, since PDFKit keeps only a font's name and size and
    /// NSFont.withSize drops the fallback. Another app's font as it is.
    public static func drawn(_ a: PDFAnnotation, scale: CGFloat = 1) -> NSFont {
        guard let f = a.font else { return Drawn.font.withSize(Drawn.font.pointSize * scale) }
        return of(f)?.font(f.pointSize * scale, TextLang.of(a.contents ?? "")) ?? f.withSize(f.pointSize * scale)
    }
    /// Klee, lighter than Chalkboard even at Demibold
    public static func thickened(_ f: NSFont) -> Bool { f.fontName.hasPrefix("Klee") }
    /// of the letter's size, as NSAttributedString's strokeWidth counts
    public static let thickening: CGFloat = 0.03
    public func sample(_ size: CGFloat) -> some View { Text(verbatim: "Aa").font(Font(font(size + 2) as CTFont)).foregroundStyle(.primary) }
}

/// Kana means Japanese; a Chinese character no Japanese font has (Hiragino Sans holds Japan's whole set) means Chinese;
/// other Chinese characters are read by the Natural Language framework alone, since Latin words beside them leave it
/// with no answer ("abcd 假设" none, "假设" simplified Chinese at 1.00). A guess too close to call follows the preferred
/// languages.
public enum TextLang {
    case latin, japanese, simplified, traditional
    nonisolated(unsafe) private static let known = NSCache<NSString, Box>()
    private final class Box { let lang: TextLang; init(_ l: TextLang) { lang = l } }
    public static func of(_ words: String) -> TextLang {
        if let b = known.object(forKey: words as NSString) { return b.lang }
        let lang = read(words)
        known.setObject(Box(lang), forKey: words as NSString)
        return lang
    }
    private static func read(_ words: String) -> TextLang {
        var han = String.UnicodeScalarView()
        for u in words.unicodeScalars {
            switch u.value {
            case 0x3040...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9D: return .japanese
            case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x2FA1F: han.append(u)
            default: break
            }
        }
        guard !han.isEmpty else { return .latin }
        let chinese = han.contains { !japanese($0) }
        let r = NLLanguageRecognizer()
        r.languageConstraints = chinese ? [.simplifiedChinese, .traditionalChinese] : [.japanese, .simplifiedChinese, .traditionalChinese]
        r.processString(String(han))
        let p = r.languageHypotheses(withMaximum: 3)
        let ranked = p.sorted { $0.value > $1.value }
        if let top = ranked.first, top.value - (ranked.dropFirst().first?.value ?? 0) > 0.2 { return lang(top.key) }
        for l in Locale.preferredLanguages {
            if l.hasPrefix("ja"), !chinese { return .japanese }
            if l.hasPrefix("zh-Hant") || l.hasPrefix("zh-TW") || l.hasPrefix("zh-HK") { return .traditional }
            if l.hasPrefix("zh") { return .simplified }
        }
        return ranked.first.map { lang($0.key) } ?? .simplified
    }
    private static func japanese(_ u: Unicode.Scalar) -> Bool {
        var chars = Array(String(u).utf16), glyphs = [CGGlyph](repeating: 0, count: chars.count)
        return CTFontGetGlyphsForCharacters(japaneseFont, &chars, &glyphs, chars.count)
    }
    nonisolated(unsafe) private static let japaneseFont = CTFontCreateWithName("HiraginoSans-W3" as CFString, 12, nil)
    private static func lang(_ l: NLLanguage) -> TextLang { l == .japanese ? .japanese : l == .traditionalChinese ? .traditional : .simplified }
}

/// a font macOS keeps for download, asked for once, as Pages fetches a document's fonts; the texts drawn again when it comes
enum FontFetch {
    nonisolated(unsafe) private static var asked = Set<String>()
    private static let lock = NSLock()
    static let arrived = Notification.Name("ProofFontArrived")
    static func ensure(_ name: String) {
        lock.lock(); defer { lock.unlock() }
        guard !asked.contains(name), NSFont(name: name, size: 12) == nil else { return }
        asked.insert(name)
        let want = [CTFontDescriptorCreateWithAttributes([kCTFontNameAttribute: name] as CFDictionary)] as CFArray
        CTFontDescriptorMatchFontDescriptorsWithProgressHandler(want, nil) { state, _ in
            if state == .didFinish { DispatchQueue.main.async { NotificationCenter.default.post(name: arrived, object: nil) } }
            return true
        }
    }
}

public struct ToolStyle: Equatable {
    public var tone: Tone
    public var width = 1
    public var shape = ShapeKind.rectangle
    public var fill = false
    public var face = TextFace.plain
    public var symbol = SymbolKind.question
    /// thin, medium and thick, in the page's points; the icon's weight for each
    public static let widths: [CGFloat] = [1, 2, 4]
    public static let weights: [Font.Weight] = [.ultraLight, .regular, .black]
    public var line: CGFloat { Self.widths[width] }
    public init(tone: Tone) { self.tone = tone }
}

// ---------- what they make ----------

public enum Drawn {
    static let kinds: Set<String> = ["Text", "FreeText", "Ink", "Square", "Circle", "Line"]
    public static func isDrawn(_ a: PDFAnnotation) -> Bool { kinds.contains(a.type ?? "") }
    static func isArrow(_ a: PDFAnnotation) -> Bool { a.type == "Line" && (a.endLineStyle != .none || a.startLineStyle != .none) }
    /// for the list
    public static func title(_ a: PDFAnnotation) -> String {
        switch a.type {
        case "Text": return String(localized: "Sticky Note", comment: "Markup tool and annotation kind")
        case "FreeText": return String(localized: "Text", comment: "Markup tool: text written on the page")
        case "Ink": return SymbolKind.of(a).map { String(localized: $0.title) } ?? String(localized: "Drawing", comment: "Annotation kind: a drawing made with the pen")
        case "Square": return String(localized: "Rectangle", comment: "A shape the Shape tool draws")
        case "Circle": return String(localized: "Oval", comment: "A shape the Shape tool draws")
        case "Line": return isArrow(a) ? String(localized: "Arrow", comment: "A shape the Shape tool draws") : String(localized: "Line", comment: "A shape the Shape tool draws")
        default: return ""
        }
    }
    public static func addName(_ a: PDFAnnotation) -> String {
        switch a.type {
        case "Text": return String(localized: "Add Sticky Note", comment: "Undo action name")
        case "FreeText": return String(localized: "Add Text", comment: "Undo action name: text written on the page")
        case "Ink": return SymbolKind.of(a) != nil ? String(localized: "Add Symbol", comment: "Undo action name: a symbol placed on the page") : String(localized: "Draw", comment: "Markup tool, and the undo name for a drawing made")
        case "Square": return String(localized: "Add Rectangle", comment: "Undo action name: a box drawn on the page")
        default: return String(localized: "Add Shape", comment: "Undo action name: an oval, an arrow or a line drawn on the page")
        }
    }
    public static func deleteName(_ a: PDFAnnotation) -> String {
        switch a.type {
        case "Text": return String(localized: "Delete Sticky Note", comment: "Undo action name")
        case "FreeText": return String(localized: "Delete Text", comment: "Undo action name: text written on the page")
        case "Ink": return SymbolKind.of(a) != nil ? String(localized: "Delete Symbol", comment: "Undo action name: a symbol placed on the page") : String(localized: "Delete Drawing", comment: "Undo action name")
        case "Square": return String(localized: "Delete Rectangle", comment: "Undo action name: a box drawn on the page")
        case "Circle", "Line": return String(localized: "Delete Shape", comment: "Undo action name: an oval, an arrow or a line")
        default: return String(localized: "Delete Mark", comment: "Undo action name")
        }
    }
    /// the words inside an area, a text's own words
    public static func quote(_ a: PDFAnnotation, on page: PDFPage) -> String {
        switch a.type {
        case "Square": return page.selection(for: a.bounds)?.string?.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces) ?? ""
        case "FreeText": return a.contents ?? ""
        default: return ""
        }
    }
    /// only where it is drawn (docs/PROOF-POINTER.md), so a shape's inside stays the page's; the reach in screen points
    /// (scale: the view's), the same at any zoom
    public static func taken(_ a: PDFAnnotation, _ p: CGPoint, scale: CGFloat) -> Bool {
        guard isDrawn(a) else { return false }
        let s = 1 / max(scale, 0.01)
        guard shown(a).insetBy(dx: -4 * s, dy: -4 * s).contains(p) else { return false }   // a stroke is taken 4 out
        switch a.type {
        case "Square": return !a.bounds.insetBy(dx: 6 * s, dy: 6 * s).contains(p)
        case "Circle":
            // the point's place on the ellipse's scale: 1 on the line
            let r = a.bounds, rx = r.width / 2, ry = r.height / 2
            guard rx > 0, ry > 0 else { return false }
            let dx = (p.x - r.midX) / rx, dy = (p.y - r.midY) / ry, e = (dx * dx + dy * dy).squareRoot(), unit = min(rx, ry)
            return e >= 1 - 6 * s / unit && e <= 1 + 3 * s / unit
        case "Line":
            let o = a.bounds.origin
            let from = CGPoint(x: o.x + a.startPoint.x, y: o.y + a.startPoint.y), to = CGPoint(x: o.x + a.endPoint.x, y: o.y + a.endPoint.y)
            return distance(p, from, to) <= max(4 * s, (a.border?.lineWidth ?? line) / 2 + 2 * s)
        case "Ink":
            let o = a.bounds.origin
            return (a.paths ?? []).contains { path in
                var hit = false, last: CGPoint?
                let reach = 4 * s + path.lineWidth / 2
                path.cgPath.applyWithBlock { e in
                    guard !hit else { return }
                    let q: CGPoint
                    switch e.pointee.type {
                    case .moveToPoint, .addLineToPoint: q = e.pointee.points[0]
                    case .addQuadCurveToPoint: q = e.pointee.points[1]
                    case .addCurveToPoint: q = e.pointee.points[2]
                    default: return
                    }
                    let at = CGPoint(x: o.x + q.x, y: o.y + q.y)
                    if distance(p, e.pointee.type == .moveToPoint ? at : last ?? at, at) <= reach { hit = true }   // a dot too
                    last = at
                }
                return hit
            }
        default: return true
        }
    }
    static func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let vx = b.x - a.x, vy = b.y - a.y, len2 = vx * vx + vy * vy
        let t = len2 > 0 ? max(0, min(1, ((p.x - a.x) * vx + (p.y - a.y) * vy) / len2)) : 0
        return hypot(p.x - (a.x + t * vx), p.y - (a.y + t * vy))
    }

    /// Helvetica, a PDF's standard face, the one readers fall back to when they draw a text themselves
    public static let font = TextFace.plain.font(12)
    public static let line: CGFloat = 2   // a drawing's and an area's line, in the page's points
    public static let tint: CGFloat = 0.3   // a tinted shape's inside: its colour at 30%, as a highlight lies on text
    public static let rest: TimeInterval = 1.5   // how long the pen rests before its last stroke is picked
    private static func signed(_ a: PDFAnnotation) -> PDFAnnotation { a.userName = Marks.author; a.modificationDate = Date(); return a }
    private static func border(_ w: CGFloat) -> PDFBorder { let b = PDFBorder(); b.lineWidth = w; return b }

    public static func note(at p: CGPoint, _ tone: Tone) -> PDFAnnotation {
        let s = StickyNote.size
        let a = StickyNote(bounds: CGRect(x: p.x - s / 2, y: p.y - s / 2, width: s, height: s), forType: .text, withProperties: nil)
        a.iconType = .note
        a.color = tone.color
        return signed(a)
    }
    /// its top left at the point; sized to its words as they are typed (fit)
    public static func text(at p: CGPoint, _ tone: Tone, face: TextFace = .plain) -> PDFAnnotation {
        let a = PageText(bounds: CGRect(x: p.x, y: p.y - 18, width: 24, height: 18), forType: .freeText, withProperties: nil)
        a.font = face.font(12); a.fontColor = tone.pen; a.color = .clear; a.alignment = .left
        a.border = border(0)
        return signed(a)
    }
    /// placed near the page's right edge, the box moves left rather than its words run off the page
    public static func fit(_ a: PDFAnnotation) {
        let words = (a.contents ?? "").isEmpty ? " " : a.contents!
        let edge = a.page?.bounds(for: .mediaBox).maxX ?? .greatestFiniteMagnitude
        let most = min(220, max(80, edge - a.bounds.minX - 4))
        let r = TextLines.size(words, TextFace.drawn(a), width: most)
        let w = max(24, ceil(r.width) + 8), h = ceil(r.height) + 6
        a.bounds = CGRect(x: min(a.bounds.minX, edge - w - 4), y: a.bounds.maxY - h, width: w, height: h)
    }
    /// its side dragged (Selected.swift)
    public static func fit(_ a: PDFAnnotation, width: CGFloat, keepLeft: Bool) {
        let words = (a.contents ?? "").isEmpty ? " " : a.contents!, w = max(24, width)
        let r = TextLines.size(words, TextFace.drawn(a), width: w - 8)
        let h = ceil(r.height) + 6, top = a.bounds.maxY
        a.bounds = CGRect(x: keepLeft ? a.bounds.minX : a.bounds.maxX - w, y: top - h, width: w, height: h)
    }
    /// where a mark is drawn on its page, which its outline, handles and bar frame: an ink's and a line's boxes keep
    /// room for a stroke or a head on every side
    public static func shown(_ a: PDFAnnotation) -> CGRect {
        if let n = a as? StickyNote { return n.shown }
        let w = a.border?.lineWidth ?? line, o = a.bounds.origin
        switch a.type {
        case "Ink": return inked(a.paths ?? [], at: o, width: w) ?? a.bounds
        case "Line":
            let s = CGPoint(x: o.x + a.startPoint.x, y: o.y + a.startPoint.y), e = CGPoint(x: o.x + a.endPoint.x, y: o.y + a.endPoint.y)
            return sketch(isArrow(a) ? .arrow : .line, s, e, width: w).boundingBoxOfPath.insetBy(dx: -w / 2, dy: -w / 2)
        default: return a.bounds
        }
    }
    /// The page under an ink, the ink on it, at the page's size, for the list: the drawing's box with 10 points of room
    /// and at least 60 by 60 round its middle, so a mark in the margin brings the words beside it (Zotero's reader
    /// draws this region). Made again only when the ink or its place changes.
    public static func picture(_ a: PDFAnnotation, on page: PDFPage, scale: CGFloat) -> CGImage? {
        guard a.type == "Ink", let paths = a.paths, !paths.isEmpty else { return nil }
        let box = shown(a)
        let key = PictureKey(box: box, strokes: paths.count, width: a.border?.lineWidth ?? line, color: a.color, scale: scale)
        if let kept = pictures.object(forKey: a), kept.key == key { return kept.image }
        let crop = page.bounds(for: .cropBox)
        var r = box.insetBy(dx: -10, dy: -10)
        r = r.insetBy(dx: min(0, (r.width - 60) / 2), dy: min(0, (r.height - 60) / 2)).intersection(crop)
        guard !r.isNull, r.width > 1, r.height > 1, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: Int((r.width * scale).rounded(.up)), height: Int((r.height * scale).rounded(.up)), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.addPath(CGPath(roundedRect: CGRect(origin: .zero, size: r.size), cornerWidth: 3, cornerHeight: 3, transform: nil))
        ctx.clip()
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(origin: .zero, size: r.size))
        ctx.translateBy(x: -(r.minX - crop.minX), y: -(r.minY - crop.minY))   // the crop box's corner where the page is drawn
        page.draw(with: .cropBox, to: ctx)
        let image = ctx.makeImage()
        picturesMade += 1
        if let image { pictures.setObject(Picture(key: key, image: image), forKey: a) }
        return image
    }
    private struct PictureKey: Equatable { let box: CGRect, strokes: Int, width: CGFloat, color: NSColor, scale: CGFloat }
    private final class Picture { let key: PictureKey, image: CGImage; init(key: PictureKey, image: CGImage) { self.key = key; self.image = image } }
    nonisolated(unsafe) private static let pictures = NSMapTable<PDFAnnotation, Picture>.weakToStrongObjects()
    nonisolated(unsafe) public private(set) static var picturesMade = 0   // read by the checks
    public static func inked(_ paths: [NSBezierPath], at o: CGPoint, width w: CGFloat) -> CGRect? {
        let r = paths.reduce(CGRect.null) { $0.union($1.bounds) }
        return r.isNull ? nil : r.offsetBy(dx: o.x, dy: o.y).insetBy(dx: -w / 2, dy: -w / 2)
    }
    /// 40 points, about two lines of text: a note in one margin never joins one written next in the other
    public static func near(_ a: PDFAnnotation, _ pts: [CGPoint]) -> Bool {
        let xs = pts.map(\.x), ys = pts.map(\.y)
        let box = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        return a.bounds.insetBy(dx: -40, dy: -40).intersects(box)
    }
    /// the paths it had moved with the box's corner, which a path is drawn from
    public static func join(_ a: PDFAnnotation, _ pts: [CGPoint], width: CGFloat) {
        let xs = pts.map(\.x), ys = pts.map(\.y), pad = max(line, width) * 2
        let box = a.bounds.union(CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!).insetBy(dx: -pad, dy: -pad))
        let shift = AffineTransform(translationByX: a.bounds.minX - box.minX, byY: a.bounds.minY - box.minY)
        let old = (a.paths ?? []).map { p -> NSBezierPath in let c = p.copy() as! NSBezierPath; c.transform(using: shift); return c }
        (a.paths ?? []).forEach { a.remove($0) }
        a.bounds = box
        old.forEach { a.add($0) }
        let path = NSBezierPath()
        path.move(to: CGPoint(x: pts[0].x - box.minX, y: pts[0].y - box.minY))
        for p in pts.dropFirst() { path.line(to: CGPoint(x: p.x - box.minX, y: p.y - box.minY)) }
        path.lineWidth = width; path.lineCapStyle = .round; path.lineJoinStyle = .round
        a.add(path)
    }
    /// the path kept relative to its box, as PDFKit writes an ink's
    public static func ink(_ pts: [CGPoint], _ tone: Tone, width: CGFloat = line) -> PDFAnnotation? {
        guard pts.count > 1 else { return nil }
        let xs = pts.map(\.x), ys = pts.map(\.y)
        let pad = max(line, width) * 2
        let box = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!).insetBy(dx: -pad, dy: -pad)
        let a = PDFAnnotation(bounds: box, forType: .ink, withProperties: nil)
        let path = NSBezierPath()
        path.move(to: CGPoint(x: pts[0].x - box.minX, y: pts[0].y - box.minY))
        for p in pts.dropFirst() { path.line(to: CGPoint(x: p.x - box.minX, y: p.y - box.minY)) }
        path.lineWidth = width; path.lineCapStyle = .round; path.lineJoinStyle = .round
        a.add(path)
        a.border = border(width)
        a.color = tone.pen
        return signed(a)
    }
    public static func symbol(_ kind: SymbolKind, at p: CGPoint, _ pen: NSColor, size: CGFloat = 18) -> PDFAnnotation {
        let side = size * 11 / 9   // the symbol and a stroke's width round it
        let a = PDFAnnotation(bounds: CGRect(x: p.x - side / 2, y: p.y - side / 2, width: side, height: side), forType: .ink, withProperties: nil)
        draw(kind, in: a)
        a.color = pen
        a.setValue(SymbolKind.prefix + kind.rawValue + "-" + UUID().uuidString, forAnnotationKey: .name)
        return signed(a)
    }
    /// made when placed and again when resized, so a symbol is never stretched and its weight always fits its size
    public static func draw(_ kind: SymbolKind, in a: PDFAnnotation) {
        let side = min(a.bounds.width, a.bounds.height), size = side * 9 / 11, w = size / 9, k = size / 20
        (a.paths ?? []).forEach { a.remove($0) }
        for stroke in kind.strokes {
            // a dot is a stroke of no length, drawn round by its cap
            let pts = stroke.count == 1 ? [stroke[0], CGPoint(x: stroke[0].x + 0.01, y: stroke[0].y)] : stroke
            func at(_ u: CGPoint) -> CGPoint { CGPoint(x: w + u.x * k, y: side - w - u.y * k) }
            let path = NSBezierPath()
            path.move(to: at(pts[0])); pts.dropFirst().forEach { path.line(to: at($0)) }
            path.lineWidth = w; path.lineCapStyle = .round; path.lineJoinStyle = .round
            a.add(path)
        }
        a.border = border(w)
    }
    public static func area(_ from: CGPoint, _ to: CGPoint, _ tone: Tone) -> PDFAnnotation? {
        shape(.rectangle, from, to, ToolStyle(tone: tone))
    }
    /// too small to mean anything, none
    public static func shape(_ kind: ShapeKind, _ from: CGPoint, _ to: CGPoint, _ style: ToolStyle) -> PDFAnnotation? {
        let r = CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(to.x - from.x), height: abs(to.y - from.y))
        let a: PDFAnnotation
        switch kind {
        case .rectangle, .oval:
            guard r.width > 4, r.height > 4 else { return nil }
            a = ProofShape(bounds: r, forType: kind == .oval ? .circle : .square, withProperties: nil)
            if style.fill { a.interiorColor = style.tone.color.withAlphaComponent(tint) }
        case .arrow, .line:
            guard hypot(to.x - from.x, to.y - from.y) > 6 else { return nil }
            let box = r.insetBy(dx: -(style.line * 3 + 4), dy: -(style.line * 3 + 4))   // room for the arrow's head
            a = ProofShape(bounds: box, forType: .line, withProperties: nil)
            a.startPoint = CGPoint(x: from.x - box.minX, y: from.y - box.minY)
            a.endPoint = CGPoint(x: to.x - box.minX, y: to.y - box.minY)
            if kind == .arrow { a.endLineStyle = .openArrow }
        }
        a.border = border(style.line)
        a.color = style.tone.pen
        return signed(a)
    }
    /// also the shape's outline while it is drawn, in the view's points (Sketch)
    public static func sketch(_ kind: ShapeKind, _ a: CGPoint, _ b: CGPoint, width: CGFloat) -> CGPath {
        let p = CGMutablePath(), r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
        switch kind {
        case .rectangle: p.addRect(r)
        case .oval: p.addEllipse(in: r)
        case .line: p.move(to: a); p.addLine(to: b)
        case .arrow:
            p.move(to: a); p.addLine(to: b)
            // PDFKit's open arrow: two strokes back from the tip, 30° either side of the line, three widths and four long
            let ang = atan2(b.y - a.y, b.x - a.x), len = width * 3 + 4
            for s in [-1.0, 1.0] { p.move(to: b); p.addLine(to: CGPoint(x: b.x - len * cos(ang + s * .pi / 6), y: b.y - len * sin(ang + s * .pi / 6))) }
        }
        return p
    }
}

// ---------- a shape, drawn as its preview ----------

/// Drawn with round corners and ends from the path its preview shows (Drawn.sketch); PDFKit saves this drawing as the
/// shape's picture, which other readers show. A standard rectangle, oval or line holds no corner style of its own, so
/// an app that redraws one from its border draws it sharp. Another app's shape is PDFKit's.
public final class ProofShape: PDFAnnotation {
    public override func draw(with box: PDFDisplayBox, in context: CGContext) {
        guard userName == Marks.author, let kind else { super.draw(with: box, in: context); return }
        guard shouldDisplay else { return }
        let w = border?.lineWidth ?? Drawn.line, r = bounds.insetBy(dx: w / 2, dy: w / 2), o = bounds.origin
        let path = kind.fills ? Drawn.sketch(kind, r.origin, CGPoint(x: r.maxX, y: r.maxY), width: w)
            : Drawn.sketch(kind, CGPoint(x: o.x + startPoint.x, y: o.y + startPoint.y), CGPoint(x: o.x + endPoint.x, y: o.y + endPoint.y), width: w)
        context.saveGState()
        if kind.fills, let inside = tint { context.setFillColor(inside.cgColor); context.addPath(path); context.fillPath() }
        context.setStrokeColor(color.cgColor); context.setLineWidth(w); context.setLineJoin(.round); context.setLineCap(.round)
        context.addPath(path); context.strokePath()
        context.restoreGState()
    }
    /// a PDF keeps a fill colour with no transparency, so PDFKit reads it back solid; the saved picture keeps the 30%
    public var tint: NSColor? { interiorColor.map { $0.withAlphaComponent(Drawn.tint) } }
    private var kind: ShapeKind? {
        switch type { case "Square": .rectangle; case "Circle": .oval; case "Line": Drawn.isArrow(self) ? .arrow : .line; default: nil }
    }
}
