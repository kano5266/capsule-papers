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
    /// it. Returns the PDF's and the source's URLs.
    static func build(_ name: String, _ body: String) throws -> (pdf: URL, tex: URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ProofCoreTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tex = dir.appendingPathComponent("\(name).tex")
        try ("\\documentclass{article}\n\\begin{document}\n" + body + "\n\\end{document}\n").write(to: tex, atomically: true, encoding: .utf8)
        let p = Process()
        p.executableURL = try pdflatex()
        p.arguments = ["-interaction=nonstopmode", "-synctex=1", "\(name).tex"]
        p.currentDirectoryURL = dir
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        let pdf = dir.appendingPathComponent("\(name).pdf")
        guard p.terminationStatus == 0, FileManager.default.fileExists(atPath: pdf.path) else {
            throw Missing(description: "\(name).tex did not build: \(dir.path)")
        }
        return (pdf, tex)
    }

    static func document(_ name: String, _ body: String) throws -> PDFDocument {
        let url = try build(name, body).pdf
        return try #require(PDFDocument(url: url))
    }
}
