import MarkdownSyntax
import XCTest

final class ScannerTests: XCTestCase {
    private let prefix = String(repeating: "普通文字 🙂 and text ", count: 1024)

    func testMarkupAfterLongText() {
        let examples: [(String, MarkdownInline)] = [
            ("**end**", .strong([.text("end")])),
            ("`end`", .code("end")),
            ("[end](url)", .link(.init(url: "url"), label: [.text("end")])),
            ("![end](url)", .image(.init(url: "url"), alt: [.text("end")])),
            ("<b>", .html("<b>")),
            (#"\(x\)"#, .math("x")),
            ("~~end~~", .strikethrough([.text("end")]))
        ]
        for (suffix, node) in examples {
            let doc = MarkdownDocument(parsing: prefix + suffix)
            XCTAssertEqual(doc.blocks, [.paragraph([.text(prefix), node])], suffix)
        }
    }

    func testIndexedLinkAtNonzeroOffset() {
        let label = String(repeating: "abcdef", count: 250)
        let input = "# Title\n\n" + prefix + "[" + label + "`]`](url)"
        XCTAssertEqual(
            MarkdownDocument(parsing: input).blocks.last,
            .paragraph([
                .text(prefix), .link(.init(url: "url"), label: [.text(label), .code("]")])
            ]))
    }

    func testBareLinkAfterText() {
        let url = "https://example.org"
        XCTAssertEqual(
            MarkdownDocument(parsing: "See " + url, options: .autolinks).blocks,
            [.paragraph([.text("See "), .link(.init(url: url), label: [.text(url)])])])
    }

    func testStreamingLineBoundaries() {
        var stream = MarkdownStream()
        var snapshot = MarkdownDocument()
        var input = ""
        for chunk in ["# A\n\n", "text\n\n", "a\rb\0c\n", "\n", "\tcode\n", "\nlast\n\n", "**end**"] {
            input += chunk
            stream.append(chunk).apply(to: &snapshot)
            XCTAssertEqual(snapshot, MarkdownDocument(parsing: input))
        }
    }
}
