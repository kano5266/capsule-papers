// Small papers for the tests, built with pdflatex into a folder of their own.
import Foundation
import PDFKit
import Testing

enum TestPapers {
    struct Missing: Error, CustomStringConvertible { let description: String }

    /// `swift test` runs with the shell's PATH, which a GUI or a plain login may not give: TeX's usual folders are
    /// looked in as well.
    static func pdflatex() throws -> URL {
        let path = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        for dir in path + ["/Library/TeX/texbin", "/opt/homebrew/bin", "/usr/local/bin"] {
            let u = URL(fileURLWithPath: dir).appendingPathComponent("pdflatex")
            if FileManager.default.isExecutableFile(atPath: u.path) { return u }
        }
        throw Missing(description: "pdflatex is missing (Homebrew's texlive, or MacTeX)")
    }

    /// The paper built from `body` (what goes between \begin{document} and \end{document}), with SyncTeX data beside
    /// it. Returns the PDF's and the source's URLs. `preamble` goes before \begin{document}; `runs` passes of pdflatex,
    /// two for citations to resolve.
    static func build(_ name: String, _ body: String, preamble: String = "", runs: Int = 1) throws -> (pdf: URL, tex: URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ProofCoreTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tex = dir.appendingPathComponent("\(name).tex")
        try ("\\documentclass{article}\n" + (preamble.isEmpty ? "" : preamble + "\n") + "\\begin{document}\n" + body + "\n\\end{document}\n").write(to: tex, atomically: true, encoding: .utf8)
        var p = Process()
        for _ in 0..<runs {
            p = Process()
            p.executableURL = try pdflatex()
            p.arguments = ["-interaction=nonstopmode", "-synctex=1", "\(name).tex"]
            p.currentDirectoryURL = dir
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            try p.run(); p.waitUntilExit()
        }
        let pdf = dir.appendingPathComponent("\(name).pdf")
        guard p.terminationStatus == 0, FileManager.default.fileExists(atPath: pdf.path) else {
            throw Missing(description: "\(name).tex did not build: \(dir.path)")
        }
        return (pdf, tex)
    }

    static func document(_ name: String, _ body: String, preamble: String = "", runs: Int = 1) throws -> PDFDocument {
        let url = try build(name, body, preamble: preamble, runs: runs).pdf
        return try #require(PDFDocument(url: url))
    }
}
