// A page set sideways, as the rotating package sets a wide table or figure: most of its text runs up or down the page.
import Foundation
import PDFKit

public enum Sideways {
    /// The page's rotation, as PDFKit counts it (90 a quarter turn clockwise), that sets its text upright; nil when
    /// most of its text already runs across. Measured on a test paper: its sidewaystable's page 100% up or down, a page
    /// with an arXiv stamp down the margin and an axis label 2%.
    public static func upright(_ page: PDFPage) -> Int? {
        guard let all = page.selection(for: page.bounds(for: .mediaBox)), let text = page.string as NSString? else { return nil }
        var across = 0, up = 0, down = 0
        for line in all.selectionsByLine() {
            let b = line.bounds(for: page)
            guard line.numberOfTextRanges(on: page) > 0 else { continue }
            let r = line.range(at: 0, on: page)
            guard r.location != NSNotFound, NSMaxRange(r) <= text.length else { continue }
            let letters = (text.substring(with: r) as NSString)
            let kept = letters.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.inverted)
            let lastKept = letters.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.inverted, options: .backwards)
            guard kept.location != NSNotFound else { continue }
            let n = (letters as String).filter { !$0.isWhitespace }.count
            guard n >= 3 else { continue }
            guard b.height > b.width * 1.5 else { across += n; continue }
            // the line's first and last letters, in the page's own space (bounds(for:) ignores the page's rotation)
            guard let first = page.selection(for: NSRange(location: r.location + kept.location, length: 1))?.bounds(for: page),
                  let last = page.selection(for: NSRange(location: r.location + lastKept.location, length: 1))?.bounds(for: page),
                  first.height > 0, last.height > 0 else { continue }
            if last.midY > first.midY { up += n } else { down += n }
        }
        guard up + down > across, up + down >= 40 else { return nil }
        return up >= down ? 90 : 270
    }

    /// A page told by its text, to find it again in the next build.
    public static func key(_ page: PDFPage) -> String {
        (page.string ?? "").split(whereSeparator: \.isWhitespace).prefix(40).joined(separator: " ")
    }
}
