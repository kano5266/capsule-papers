// swift-tools-version: 6.2

// What every app reading a PDF through PDFKit shares, under Proof's core, Papers' core and the chat: the file handed to
// PDFKit corrected where PDFKit would misread its words (SpaceWidths). Foundation, PDFKit and CoreGraphics alone. A
// swiftc build uses build.sh beside it.
import PackageDescription

let package = Package(
    name: "CommonPDF",
    platforms: [.macOS("15.0"), .iOS("26.0")],
    products: [.library(name: "CommonPDF", targets: ["CommonPDF"])],
    targets: [
        .target(name: "CommonPDF"),
        .testTarget(name: "CommonPDFTests", dependencies: ["CommonPDF"]),
    ],
    swiftLanguageModes: [.v5]
)
