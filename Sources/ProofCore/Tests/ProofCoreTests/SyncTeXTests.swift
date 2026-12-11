// SyncTeX both ways on a small paper of two pages, through TeX Live's parser.
import Foundation
import PDFKit
import ProofCore
import Testing

@Suite struct SyncTeXTests {
    // line 3 on the first page, line 6 on the second
    static let body = """
    Alpha bravo charlie delta echo.

    \\newpage
    Foxtrot golf hotel india juliet.
    """

    @Test func forwardLandsOnTheLinesPage() throws {
        let (pdf, tex) = try TestPapers.build("paper", Self.body)
        let doc = try #require(PDFDocument(url: pdf))
        for (line, page, word) in [(3, 1, "Alpha"), (6, 2, "Foxtrot")] {
            let boxes = forwardSearch(pdf: pdf.path, tex: tex.path, line: line)
            #expect(!boxes.isEmpty, "line \(line): no boxes")
            let picked = try #require(pickBoxes(boxes) { doc.page(at: $0 - 1)?.bounds(for: .mediaBox).size })
            #expect(picked.page == page, "line \(line)")
            #expect(doc.page(at: picked.page - 1)?.string?.contains(word) == true, "line \(line): \(word) not on its page")
        }
    }

    @Test func backwardFromTheBoxGivesTheLine() throws {
        let (pdf, tex) = try TestPapers.build("paper", Self.body)
        for line in [3, 6] {
            let box = try #require(forwardSearch(pdf: pdf.path, tex: tex.path, line: line).first { $0.rect.height > 1 })
            let found = try #require(backwardSearch(pdf: pdf.path, page: box.page, x: box.rect.midX, y: box.rect.midY))
            #expect(found.line == line)
            #expect(URL(fileURLWithPath: found.file).lastPathComponent == "paper.tex")
        }
    }

    @Test func noSyncTeXDataNoAnswer() throws {
        let (pdf, tex) = try TestPapers.build("paper", Self.body)
        try FileManager.default.removeItem(at: pdf.deletingPathExtension().appendingPathExtension("synctex.gz"))
        #expect(forwardSearch(pdf: pdf.path, tex: tex.path, line: 3).isEmpty)
        #expect(backwardSearch(pdf: pdf.path, page: 1, x: 100, y: 100) == nil)
    }
}
