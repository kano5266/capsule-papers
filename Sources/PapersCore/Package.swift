// swift-tools-version: 6.2

// Papers' core, the library with no view: papers and their folders, BibTeX read and written, metadata lookup (Crossref,
// arXiv, DBLP, Open Library, Unpaywall), merging, search, tags and Zotero's import. A swiftc build uses build.sh beside
// it.
import PackageDescription

let package = Package(
    name: "PapersCore",
    platforms: [.macOS("15.0"), .iOS("27.0")],
    products: [.library(name: "PapersCore", targets: ["PapersCore"])],
    dependencies: [.package(path: "../CommonRules"), .package(path: "../CommonPDF")],
    targets: [
        // sites.json is read from the app's resources, where its build copies it
        .target(name: "PapersCore", dependencies: [.product(name: "CommonRules", package: "CommonRules"), .product(name: "CommonPDF", package: "CommonPDF")],
                exclude: ["Retrieval/sites.json"]),
        .testTarget(name: "PapersCoreTests", dependencies: ["PapersCore"]),
    ],
    swiftLanguageModes: [.v5]
)
