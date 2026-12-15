// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MarkdownSyntax",
    platforms: [.iOS(.v15), .macOS(.v10_15), .tvOS(.v13), .watchOS(.v6)],
    products: [.library(name: "MarkdownSyntax", targets: ["MarkdownSyntax"])],
    targets: [
        .target(name: "MarkdownSyntax"),
        .testTarget(name: "MarkdownSyntaxTests", dependencies: ["MarkdownSyntax"])
    ]
)
