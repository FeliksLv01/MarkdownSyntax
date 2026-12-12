// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RichMarkdownSyntax",
    products: [.library(name: "RichMarkdownSyntax", targets: ["RichMarkdownSyntax"])],
    targets: [
        .target(name: "RichMarkdownSyntax"),
        .testTarget(name: "RichMarkdownSyntaxTests", dependencies: ["RichMarkdownSyntax"])
    ]
)
