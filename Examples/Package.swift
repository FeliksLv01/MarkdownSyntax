// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Examples",
    platforms: [.macOS(.v10_15)],
    dependencies: [.package(name: "MarkdownSyntax", path: "..")],
    targets: [
        .executableTarget(
            name: "Inspect",
            dependencies: [.product(name: "MarkdownSyntax", package: "MarkdownSyntax")])
    ])
