// a page's characters and the lines built from them, and what a card shows. Lines are built from the characters' boxes,
// as PDFKit's line pieces come out of order in ACM papers and split a justified line at a wide space. PDFKit only: the
// command-line checks run this same file.
import PDFKit

public enum CiteFinder {
    struct Line { var rect: CGRect; var text: String }
    /// `text` for the trial; `mark` a point to dot on the first piece's page.
    public struct Entry {
        public var pieces: [(page: PDFPage, rect: CGRect)]; public var text: String; public var mark: CGPoint? = nil
        public init(pieces: [(page: PDFPage, rect: CGRect)], text: String, mark: CGPoint? = nil) { self.pieces = pieces; self.text = text; self.mark = mark }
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

    /// A page's characters with their boxes, each from a one-character selection (4 ms a page): PDFKit's
    /// characterBounds(at:) counts characters otherwise than the page's string, its boxes drifting a line and more down
    /// a page. The boxes are the line's height; their median height is the page's line.
    public final class PageText {
        public let chars: [(rect: CGRect, c: Character)]
        let height: CGFloat
        /// The characters the page shows: a copy drawn outside the clip is left out (HiddenText.swift).
        public init(_ page: PDFPage) {
            let s = (page.string ?? "") as NSString
            let hidden = HiddenText.of(page)
            var out: [(CGRect, Character)] = []
            out.reserveCapacity(s.length)
            for i in 0..<s.length {
                guard let u = UnicodeScalar(s.character(at: i)), !Character(u).isWhitespace,
                      let r = page.selection(for: NSRange(location: i, length: 1))?.bounds(for: page), r.width > 0.1, r.height > 0.1,
                      !hidden.hides(r) else { continue }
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
}
