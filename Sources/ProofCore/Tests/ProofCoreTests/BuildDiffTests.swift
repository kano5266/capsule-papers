// What a rebuild changed, from two builds of a small paper.
import PDFKit
import ProofCore
import Testing

@Suite struct BuildDiffTests {
    static let first = """
    We study how a reader moves through a paper, from a figure to its mention and back again, and count each trip.
    """
    static let second = """
    Every trip has a cost in time, and the cost grows with the number of pages that lie between the two places.
    """
    static let third = """
    A card that shows the target where the reader already is would remove both halves of the trip at once.
    """

    @Test func sameTextNoChange() throws {
        let body = [Self.first, Self.second, Self.third].joined(separator: "\n\n")
        let r = BuildDiff.compare(before: try TestPapers.document("before", body), now: try TestPapers.document("now", body))
        #expect(r.changes.isEmpty)
    }

    @Test func oneRewordedSentenceOneChange() throws {
        let before = [Self.first, Self.second, Self.third].joined(separator: "\n\n")
        let now = before.replacingOccurrences(of: "has a cost in time", with: "takes a few seconds")
        let r = BuildDiff.compare(before: try TestPapers.document("before", before), now: try TestPapers.document("now", now))
        #expect(r.changes.count == 1)
        let c = try #require(r.changes.first)
        #expect(c.gone.contains("cost in time"))
        #expect(c.new.contains("few seconds"))
        #expect(!c.before.isEmpty && !c.now.isEmpty)
    }

    @Test func movedParagraphNotMarked() throws {
        let before = [Self.first, Self.second, Self.third].joined(separator: "\n\n")
        let now = [Self.first, Self.third, Self.second].joined(separator: "\n\n")
        let r = BuildDiff.compare(before: try TestPapers.document("before", before), now: try TestPapers.document("now", now))
        #expect(r.changes.isEmpty, "\(r.changes.map { "\($0.gone) → \($0.new)" })")
    }
}
