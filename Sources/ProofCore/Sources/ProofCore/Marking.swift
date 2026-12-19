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

// ---------- the colours ----------

/// Preview's five. Its yellow is read from a PDF Preview marked, the others drawn to sit with it. Opaque, as Preview
/// writes them: PDFKit, Preview and Zotero multiply a highlight onto the page. An underline takes the colour's pen, the
/// hue deep enough for a line to read on white. Black is the pen's alone, never a mark's.
public enum Tone: String, CaseIterable, Codable {
    case yellow, green, blue, pink, purple, black
    public static var allCases: [Tone] { [.yellow, .green, .blue, .pink, .purple] }
    public static var pens: [Tone] { allCases + [.black] }
    public var color: NSColor {
        switch self {
        case .yellow: return NSColor(srgbRed: 0.980, green: 0.804, blue: 0.353, alpha: 1)
        case .green: return NSColor(srgbRed: 0.553, green: 0.851, blue: 0.443, alpha: 1)
        case .blue: return NSColor(srgbRed: 0.475, green: 0.718, blue: 0.980, alpha: 1)
        case .pink: return NSColor(srgbRed: 0.980, green: 0.537, blue: 0.659, alpha: 1)
        case .purple: return NSColor(srgbRed: 0.761, green: 0.608, blue: 0.937, alpha: 1)
        case .black: return NSColor(srgbRed: 0.62, green: 0.62, blue: 0.64, alpha: 1)
        }
    }
    public var pen: NSColor {
        switch self {
        case .yellow: return NSColor(srgbRed: 0.85, green: 0.62, blue: 0.0, alpha: 1)
        case .green: return NSColor(srgbRed: 0.16, green: 0.62, blue: 0.27, alpha: 1)
        case .blue: return NSColor(srgbRed: 0.04, green: 0.44, blue: 0.92, alpha: 1)
        case .pink: return NSColor(srgbRed: 0.88, green: 0.16, blue: 0.38, alpha: 1)
        case .purple: return NSColor(srgbRed: 0.58, green: 0.27, blue: 0.82, alpha: 1)
        case .black: return NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1)
        }
    }
    public var title: LocalizedStringResource {
        switch self {
        case .yellow: return LocalizedStringResource("Yellow", comment: "Mark colour")
        case .green: return LocalizedStringResource("Green", comment: "Mark colour")
        case .blue: return LocalizedStringResource("Blue", comment: "Mark colour")
        case .pink: return LocalizedStringResource("Pink", comment: "Mark colour")
        case .purple: return LocalizedStringResource("Purple", comment: "Mark colour")
        case .black: return LocalizedStringResource("Black", comment: "Pen colour")
        }
    }
    /// used again by the keys
    public static var last: Tone {
        get { UserDefaults.standard.string(forKey: "markTone").flatMap(Tone.init) ?? .yellow }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "markTone") }
    }
    /// a mark Preview or Zotero made has a colour of its own
    static func nearest(_ c: NSColor) -> Tone {
        guard let s = c.usingColorSpace(.sRGB) else { return .yellow }
        func d(_ x: NSColor) -> CGFloat { pow(x.redComponent - s.redComponent, 2) + pow(x.greenComponent - s.greenComponent, 2) + pow(x.blueComponent - s.blueComponent, 2) }
        return pens.min { min(d($0.color), d($0.pen)) < min(d($1.color), d($1.pen)) } ?? .yellow
    }
}

/// what a colour on the bar makes
public enum MarkKind: String {
    case highlight, underline
    public var subtype: PDFAnnotationSubtype { self == .underline ? .underline : .highlight }
    public static var last: MarkKind {
        get { UserDefaults.standard.string(forKey: "markKind").flatMap(MarkKind.init) ?? .highlight }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "markKind") }
    }
}

// ---------- a mark ----------

public enum Marks {
    static let kinds: Set<String> = ["Highlight", "Underline", "StrikeOut"]
    public static func isMark(_ a: PDFAnnotation) -> Bool { kinds.contains(a.type ?? "") && a.userName != flash }
    /// the signature of the line \lv shows for a moment (Reader.show): a highlight of Proof's own, never a mark
    public static let flash = "Proof: the line shown"
    /// the Mac's user name, as Preview signs; never "Capsule", which Capsule Note takes for its own and removes when it
    /// saves
    public static var author: String { let n = NSFullUserName(); return n.isEmpty || n == "Capsule" ? NSUserName() : n }

    /// one a page, each line a quadrilateral: relative to the mark's bounds, each line's top left, top right, bottom
    /// left and bottom right, as Preview writes them
    public static func make(_ sel: PDFSelection, _ type: PDFAnnotationSubtype, _ tone: Tone) -> [(PDFAnnotation, PDFPage)] {
        var out: [(PDFAnnotation, PDFPage)] = []
        let byLine = sel.selectionsByLine()
        for page in sel.pages {
            let lines = byLine.filter { $0.pages.first === page }.map { $0.bounds(for: page) }.filter { $0.width > 0.5 && $0.height > 0.5 }
            guard !lines.isEmpty else { continue }
            let box = lines.reduce(CGRect.null) { $0.union($1) }
            let a = PDFAnnotation(bounds: box, forType: type, withProperties: nil)
            a.quadrilateralPoints = lines.flatMap { r in
                [CGPoint(x: r.minX - box.minX, y: r.maxY - box.minY), CGPoint(x: r.maxX - box.minX, y: r.maxY - box.minY),
                 CGPoint(x: r.minX - box.minX, y: r.minY - box.minY), CGPoint(x: r.maxX - box.minX, y: r.minY - box.minY)]
            }.map { NSValue(point: $0) }
            a.color = type == .highlight ? tone.color : tone.pen
            a.userName = author
            a.modificationDate = Date()
            out.append((a, page))
        }
        return out
    }
    /// in the page's space; a mark with no quadrilaterals, its bounds
    public static func lines(_ a: PDFAnnotation) -> [CGRect] {
        guard let q = a.quadrilateralPoints?.map({ $0.pointValue }), q.count >= 4 else { return [Drawn.shown(a)] }
        return stride(from: 0, through: q.count - 4, by: 4).map { i in
            let xs = q[i..<i + 4].map(\.x), ys = q[i..<i + 4].map(\.y)
            return CGRect(x: a.bounds.minX + xs.min()!, y: a.bounds.minY + ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        }
    }
    /// a word broken at a line's end joined again
    public static func text(_ a: PDFAnnotation, on page: PDFPage) -> String {
        var out = ""
        for r in lines(a) {
            guard let s = page.selection(for: r.insetBy(dx: 0, dy: r.height * 0.3))?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { continue }
            if out.hasSuffix("-") { out.removeLast(); out += s } else { out += (out.isEmpty ? "" : " ") + s }
        }
        return out
    }
    /// a row of the list, on the Mac and the iPad: the words, an ink's picture, the note, else the kind when no picture shows it
    public static func listed(_ a: PDFAnnotation, on page: PDFPage, scale: CGFloat) -> (quote: String, ink: CGImage?, note: String) {
        let drawn = Drawn.isDrawn(a), ink = Drawn.picture(a, on: page, scale: scale)
        let note = a.type == "FreeText" ? "" : (a.contents ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let kind = ink != nil ? "" : drawn ? Drawn.title(a)
            : a.type == "Underline" ? String(localized: "Underline", comment: "Mark kind") : a.type == "StrikeOut" ? String(localized: "Strike Through", comment: "Mark kind") : ""
        return (drawn ? Drawn.quote(a, on: page) : text(a, on: page), ink, note.isEmpty ? kind : note)
    }
    /// in reading order: the left column before the right, then down
    public static func onPage(_ page: PDFPage) -> [PDFAnnotation] {
        let half = page.bounds(for: .mediaBox).midX
        return page.annotations.filter { isMark($0) || Drawn.isDrawn($0) }.sorted { a, b in
            let ca = a.bounds.minX >= half ? 1 : 0, cb = b.bounds.minX >= half ? 1 : 0
            return ca != cb ? ca < cb : a.bounds.maxY > b.bounds.maxY
        }
    }
    /// the one put on last first; what the tools drew is taken by the press itself (Selected.swift, target)
    public static func at(_ p: CGPoint, on page: PDFPage) -> PDFAnnotation? {
        page.annotations.reversed().first { isMark($0) && lines($0).contains { $0.insetBy(dx: -1, dy: -1).contains(p) } }
    }
    /// a text's is its words' (its own colour is its box's ground, clear)
    public static func tone(_ a: PDFAnnotation) -> Tone { Tone.nearest(a.type == "FreeText" ? a.fontColor ?? .black : a.color) }
    /// laid in the colour's fill, else drawn in its pen
    public static func filled(_ a: PDFAnnotation) -> Bool { a.type == "Highlight" || a.type == "Text" }
    public static func hasNote(_ a: PDFAnnotation) -> Bool { !(a.contents ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
