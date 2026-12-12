import RichMarkdownSyntax
import XCTest

final class StreamTests: XCTestCase {
    func testStablePrefix() {
        var stream = MarkdownStream()
        var document = MarkdownDocument()
        stream.append("# Stable\n\nnew").apply(to: &document)
        let update = stream.append(" text")
        XCTAssertEqual(update.replaceFrom, 1)
        XCTAssertEqual(update.blocks, [.paragraph([.text("new text")])])
        update.apply(to: &document)
        XCTAssertEqual(document, MarkdownDocument(parsing: "# Stable\n\nnew text"))
    }

    func testForwardDefinitionInvalidatesEarlierBlocks() {
        var stream = MarkdownStream()
        var document = MarkdownDocument()
        stream.append("[link][ref]\n\n").apply(to: &document)
        let update = stream.append("[ref]: example")
        XCTAssertEqual(update.replaceFrom, 0)
        update.apply(to: &document)
        XCTAssertEqual(document.blocks, [.paragraph([.link(.init(url: "example"), label: [.text("link")])])])
    }

    func testFenceState() {
        var stream = MarkdownStream()
        var document = MarkdownDocument()
        stream.append("~~~swift\nlet n = 1\n").apply(to: &document)
        XCTAssertEqual(document.blocks, [.code(language: "swift", source: "let n = 1\n", isClosed: false)])
        stream.append("~~~").apply(to: &document)
        XCTAssertEqual(document.blocks, [.code(language: "swift", source: "let n = 1\n", isClosed: true)])
    }

    func testPrefixesMatchBatch() {
        let sources = [
            "# 中文\n\n~~~swift\nx\n\ny\n~~~\n\n$$\nx\n\ny\n$$\n\nHello **world**",
            "- first\n\n- second\n  - nested\n\n  continued\n\nend",
            "[label][ref]\n\nextra\n\n[ref]: https://example.org \"title\"\n\n[ref]",
            "# H\r\n\r\n> q\r\n\r\n|a|b|\r\n|:-|-:|\r\n|1|2|",
            "section\n===\n\n\\[\na\n\nb\n\\]\n\n🧑🏽‍💻",
            "~~~\n\n~~~\n\n- [x] done\n\n- [ ] todo\n"
        ]
        for source in sources {
            for width in [1, 2, 7, 20] {
                var stream = MarkdownStream()
                var document = MarkdownDocument()
                var prefix = ""
                var rest = source[...]
                while !rest.isEmpty {
                    let chunk = String(rest.prefix(width))
                    rest = rest.dropFirst(width)
                    prefix += chunk
                    stream.append(chunk).apply(to: &document)
                    XCTAssertEqual(document, MarkdownDocument(parsing: prefix), prefix)
                }
            }
        }
    }
}
