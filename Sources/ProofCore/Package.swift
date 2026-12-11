// swift-tools-version: 6.2

// Proof's core, what a PDF holds with no view: SyncTeX with TeX Live's parser, the build diff, citations and links,
// hidden text, sideways pages, and the marks, drawings and notes. An Xcode project takes it through this manifest; a
// swiftc build uses build.sh beside it.
import PackageDescription

let package = Package(
    name: "ProofCore",
    platforms: [.macOS("26.0"), .iOS("27.0")],
    products: [.library(name: "ProofCore", targets: ["ProofCore"])],
    targets: [
        .target(name: "SyncTeXParser", cSettings: [.unsafeFlags(["-w"])], linkerSettings: [.linkedLibrary("z")]),
        .target(name: "ProofCore", dependencies: ["SyncTeXParser"]),
        .testTarget(name: "ProofCoreTests", dependencies: ["ProofCore"]),
    ],
    swiftLanguageModes: [.v5]
)
