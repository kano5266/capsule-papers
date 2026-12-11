// swift-tools-version: 6.2

// The rules the cores and the frame share: tag names, the tags in a Markdown file's YAML head, an app's list of tags,
// the tags offered from a thing's own words, and a failed write's words. Foundation and NaturalLanguage alone. A swiftc
// build uses build.sh beside it.
import PackageDescription

let package = Package(
    name: "CommonRules",
    platforms: [.macOS("26.0"), .iOS("27.0")],
    products: [.library(name: "CommonRules", targets: ["CommonRules"])],
    targets: [
        .target(name: "CommonRules"),
        .testTarget(name: "CommonRulesTests", dependencies: ["CommonRules"]),
    ],
    swiftLanguageModes: [.v5]
)
