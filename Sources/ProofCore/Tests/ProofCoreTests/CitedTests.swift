// a reference's citations as its card counts them
import PDFKit
import Testing
@testable import ProofCore

@Suite struct CitedTests {
    /// natbib links the names and the year apart ("Brown et al. (2020)"): one citation, not two, in a table's tight
    /// rows too, where the mention read round a link meets the next row's link to another reference.
    @Test func namesAndYearAreOneCitation() throws {
        let doc = try TestPapers.document("cited", #"""
        As \citet{brown} showed, models learn from a few examples.

        \renewcommand{\arraystretch}{0.8}
        \begin{tabular}{ll}
        GPT-3 & \citet{brown} \\
        Gopher & \citet{rae} \\
        GPT-3 & \citet{brown} \\
        \end{tabular}

        \begin{thebibliography}{2}
        \bibitem[Brown et~al.(2020)Brown, Mann, and Ryder]{brown} T.~Brown, B.~Mann, and N.~Ryder. Language models are few-shot learners. 2020.
        \bibitem[Rae et~al.(2021)Rae, Borgeaud, and Cai]{rae} J.~W. Rae, S.~Borgeaud, and T.~Cai. Scaling language models. 2021.
        \end{thebibliography}
        """#, preamble: "\\usepackage[round]{natbib}\n\\usepackage{hyperref}", runs: 2)
        let s = CiteSearch(doc)
        for i in 0..<doc.pageCount { s.readCitations(onPage: i) }
        let counts = s.cited.map { $0.citations.count }
        #expect(counts == [3, 1])
    }
}
