// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MarkdownBenchmarks",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(name: "MarkdownSyntax", path: ".."),
        .package(name: "swift-markdown", path: ".build/upstream/swift-markdown-source")
    ],
    targets: [
        .executableTarget(name: "StreamBenchmark", dependencies: [.product(name: "MarkdownSyntax", package: "MarkdownSyntax")]),
        .executableTarget(
            name: "Benchmark",
            dependencies: [
                .product(name: "MarkdownSyntax", package: "MarkdownSyntax"),
                .product(name: "Markdown", package: "swift-markdown")
            ])
    ])
