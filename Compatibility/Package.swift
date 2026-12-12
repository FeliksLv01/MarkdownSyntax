// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Conformance", dependencies: [.package(name: "MarkdownSyntax", path: "..")],
    targets: [.executableTarget(name: "Probe", dependencies: [.product(name: "MarkdownSyntax", package: "MarkdownSyntax")])])
