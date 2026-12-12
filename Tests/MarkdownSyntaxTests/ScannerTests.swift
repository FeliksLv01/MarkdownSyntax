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

    func testAutolinkCandidatesAndBoundaries() {
        let plain = String(repeating: "Some short words. ", count: 1024)
        let suffix = "HTTPS://example.org/路径 <b>www.example.org</b> a@b.c"
        let document = MarkdownDocument(parsing: plain + suffix, options: .autolinks)
        XCTAssertEqual(
            document.blocks,
            [
                .paragraph([
                    .text(plain), .link(.init(url: "HTTPS://example.org/路径"), label: [.text("HTTPS://example.org/路径")]),
                    .text(" "), .html("<b>"), .text("www.example.org"), .html("</b>"), .text(" "),
                    .link(.init(url: "mailto:a@b.c"), label: [.text("a@b.c")])
                ])
            ])
    }

    func testAutolinkAfterSlashAndBeforeHTML() {
        let source = "note/WWW.example.org<b>ok</b> ftp://example.org"
        XCTAssertEqual(
            MarkdownDocument(parsing: source, options: .autolinks).blocks,
            [
                .paragraph([
                    .text("note/"), .link(.init(url: "http://WWW.example.org"), label: [.text("WWW.example.org")]),
                    .html("<b>"), .text("ok"), .html("</b>"), .text(" "),
                    .link(.init(url: "ftp://example.org"), label: [.text("ftp://example.org")])
                ])
            ])
    }

    func testHTMLBoundariesInsideAttributesAndComments() {
        let tag = #"<span title="a > b < c">"#
        let source = "a " + tag + "<x-1>中</x-1></span><!-- x > y --> end"
        XCTAssertEqual(
            MarkdownDocument(parsing: source).blocks,
            [
                .paragraph([
                    .text("a "), .html(tag), .html("<x-1>"), .text("中"), .html("</x-1>"),
                    .html("</span>"), .html("<!-- x > y -->"), .text(" end")
                ])
            ])
    }

    func testMultilineWhitespaceAndUnicode() {
        XCTAssertEqual(
            MarkdownDocument(parsing: "中  \n  文 \n  *three*\nend").blocks,
            [.paragraph([.text("中"), .hardBreak, .text("文"), .softBreak, .emphasis([.text("three")]), .softBreak, .text("end")])])
    }

    func testFailedClosersDoNotHideLaterOpeners() {
        let unmatched = String(repeating: "b_ ", count: 300)
        let source = "*a " + unmatched + "_ok_ end*"
        XCTAssertEqual(
            MarkdownDocument(parsing: source).blocks,
            [
                .paragraph([
                    .emphasis([.text("a " + unmatched), .emphasis([.text("ok")]), .text(" end")])
                ])
            ])
    }
}
