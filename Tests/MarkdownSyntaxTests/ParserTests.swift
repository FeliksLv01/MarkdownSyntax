import MarkdownSyntax
import XCTest

final class ParserTests: XCTestCase {
    func testMixedInline() {
        XCTAssertEqual(
            MarkdownDocument(parsing: #"中文 \(a_b * c\) 和 `\(code\)`"#).blocks,
            [
                .paragraph([.text("中文 "), .math("a_b * c"), .text(" 和 "), .code(#"\(code\)"#)])
            ])
    }

    func testDoubleTildeAndSingleDollar() {
        XCTAssertEqual(
            MarkdownDocument(parsing: "~x~ $5 ~~y~~").blocks,
            [.paragraph([.text("~x~ $5 "), .strikethrough([.text("y")])])])
    }

    func testEscapedAndIncomplete() {
        XCTAssertEqual(MarkdownDocument(parsing: #"\\(literal\\)"#).blocks, [.paragraph([.text(#"\(literal\)"#)])])
        XCTAssertEqual(MarkdownDocument(parsing: #"\(open"#).blocks, [.paragraph([.text("(open")])])
        XCTAssertEqual(MarkdownDocument(parsing: "$$\nx").blocks, [.paragraph([.text("$$"), .softBreak, .text("x")])])
    }

    func testDisplayAndLiteralBlocks() {
        let input = "## Title\r\n$$\r\nx\r\n$$\r\n\\[y\\]\r\n~~~swift\r\n$$code$$\r\n~~~"
        XCTAssertEqual(
            MarkdownDocument(parsing: input).blocks,
            [
                .heading(level: 2, content: [.text("Title")]), .math("x"), .math("y"),
                .code(language: "swift", source: "$$code$$\n", isClosed: true)
            ])
    }

    func testPartialListAndTable() {
        XCTAssertEqual(
            MarkdownDocument(parsing: "- A\n- ").blocks,
            [
                .list(
                    start: nil,
                    items: [
                        .init(blocks: [.paragraph([.text("A")])]), .init(blocks: [])
                    ])
            ])
        XCTAssertEqual(
            MarkdownDocument(parsing: "| A | B |\n| :--").blocks,
            [.paragraph([.text("| A | B |"), .softBreak, .text("| :–")])])
        XCTAssertEqual(MarkdownDocument(parsing: "`--`").blocks, [.paragraph([.code("--")])])
    }

    func testNestedTasksAndLooseList() {
        let input = "- [x] yes\n- [ ] no\n  - child\n\n- third"
        let nested = MarkdownBlock.list(start: nil, items: [.init(blocks: [.paragraph([.text("child")])])])
        XCTAssertEqual(
            MarkdownDocument(parsing: input).blocks,
            [
                .list(
                    start: nil,
                    items: [
                        .init(checked: true, loose: true, blocks: [.paragraph([.text("yes")])]),
                        .init(checked: false, loose: true, blocks: [.paragraph([.text("no")]), nested]),
                        .init(loose: true, blocks: [.paragraph([.text("third")])])
                    ])
            ])
    }

    func testTable() {
        let input = "|a|b|\n|:-|-:|\n|\\(c\\)|`d`|"
        XCTAssertEqual(
            MarkdownDocument(parsing: input).blocks,
            [
                .table(
                    .init(
                        alignments: [.left, .right], header: [[.text("a")], [.text("b")]],
                        rows: [[[.math("c")], [.code("d")]]]))
            ])
    }

    func testReferenceScope() {
        let input = "[link][Key]\n\n~~~\n[key]: https://wrong.org\n~~~\n\n[key]: https://example.org \"title\"\n[key]: later"
        XCTAssertEqual(
            MarkdownDocument(parsing: input).blocks,
            [
                .paragraph([.link(.init(url: "https://example.org", title: "title"), label: [.text("link")])]),
                .code(language: "", source: "[key]: https://wrong.org\n", isClosed: true)
            ])
    }

    func testHeadingStyles() {
        XCTAssertEqual(
            MarkdownDocument(parsing: "## Title ###\n\nA\nB\n---").blocks,
            [
                .heading(level: 2, content: [.text("Title")]),
                .heading(level: 2, content: [.text("A"), .softBreak, .text("B")])
            ])
    }
}
