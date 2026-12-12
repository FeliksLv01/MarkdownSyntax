// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MarkdownSyntax",
    products: [.library(name: "MarkdownSyntax", targets: ["MarkdownSyntax"])],
    targets: [
        .target(name: "MarkdownSyntax"),
        .testTarget(name: "MarkdownSyntaxTests", dependencies: ["MarkdownSyntax"])
    ]
)
