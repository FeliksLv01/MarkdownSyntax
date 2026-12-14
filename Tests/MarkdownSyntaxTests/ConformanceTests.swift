import MarkdownSyntax
import XCTest

/// Parser cases adapted from swift-cmark 0.9.0 api_test/main.c.
final class ConformanceTests: XCTestCase {
    func testLineEndings() {
        let items = ["a", "b", "c", "d"].map { MarkdownListItem(blocks: [.paragraph([.text($0)])]) }
        XCTAssertEqual(MarkdownDocument(parsing: "- a\n- b\r\n- c\r- d").blocks, [.list(start: nil, items: items)])
        XCTAssertEqual(MarkdownDocument(parsing: "```\nline\n```").blocks, [.code(language: "", source: "line\n", isClosed: true)])
        var stream = MarkdownStream()
        var doc = MarkdownDocument()
        stream.append("line1\r").apply(to: &doc)
        stream.append("\nline2\r\n").apply(to: &doc)
        XCTAssertEqual(doc.blocks, [.paragraph([.text("line1"), .softBreak, .text("line2")])])
    }

    func testNumericEntities() {
        for (key, value) in ["0": "�", "55295": "\u{D7FF}", "xD800": "�", "xDFFF": "�", "57344": "\u{E000}", "x10FFFF": "\u{10FFFF}", "x110000": "�", "x80000000": "�", "xFFFFFFFF": "�", "99999999": "�", "": "&#;", "x": "&#x;", "999999999": "&#999999999;", "x000000041": "&#x000000041;"] {
            XCTAssertEqual(MarkdownDocument(parsing: "&#\(key);").blocks, [.paragraph([.text(value)])], key)
        }
    }

    func testInlineOnly() {
        let doc = MarkdownDocument(parsing: "# My heading\n> My block quote\n\n- List item\n\n[link](https://github.com)\n", options: .inlineOnly)
        XCTAssertEqual(doc.blocks, [.paragraph([.text("# My heading"), .softBreak, .text("> My block quote"), .softBreak, .softBreak, .text("- List item"), .softBreak, .softBreak, .link(.init(url: "https://github.com"), label: [.text("link")]), .softBreak])])
    }

    func testPreserveWhitespace() {
        for s in [" ", "    ", "hello", "hello ", " hello", "    hello", "hello    ", "hel\nlo", "hel\n\nlo", "hel\nworld\nlo", " hel \n world \n lo ", "  hello \n  \n world  ", "\n", "\n\n\n", "\nHello", "Hello\n", "\nHello\n"] {
            XCTAssertEqual(MarkdownDocument(parsing: s, options: .preserveWhitespace).blocks, [.paragraph([.text(s)])])
        }
    }

    func testAttributes() {
        for s in ["^[]", "^[](", "^[])", "^[])("] {
            XCTAssertEqual(MarkdownDocument(parsing: s, options: .attributes).blocks, [.paragraph([.text(s)])])
        }
        for value in ["", "rainbow: 'extreme'"] {
            XCTAssertEqual(MarkdownDocument(parsing: "^[](\(value))", options: .attributes).blocks, [.paragraph([.attributes(value, [])])])
        }
    }

    func testAttributeReferences() {
        var stream = MarkdownStream(options: .attributes)
        var doc = MarkdownDocument()
        for s in ["^[a][1], [link][2], ^[b][3], ^[c][1]\n\n", "^[1]: rainbow: 'fun'\n[2]: https://www.example.com\nLorem ipsum\n\n", "^[3]: universe: 42\n"] {
            stream.append(s).apply(to: &doc)
        }
        XCTAssertEqual(doc.blocks, [.paragraph([.attributes("rainbow: 'fun'", [.text("a")]), .text(", "), .link(.init(url: "https://www.example.com"), label: [.text("link")]), .text(", "), .attributes("universe: 42", [.text("b")]), .text(", "), .attributes("rainbow: 'fun'", [.text("c")])]), .paragraph([.text("Lorem ipsum")])])
    }

    func testBoundedRun() {
        let run = String(repeating: "*", count: 10000)
        let source = run + "x" + run
        XCTAssertEqual(MarkdownDocument(parsing: source).blocks, [.paragraph([.text(source)])])
    }

    func testEscapedBacktickBeforeCodeSpanInLongParagraph() {
        let prefix = String(repeating: "a ", count: 600)
        let shortDoc = MarkdownDocument(parsing: #"a \``code`"#)
        let longDoc = MarkdownDocument(parsing: prefix + #"\``code`"#)
        XCTAssertEqual(shortDoc.blocks, [.paragraph([.text("a `"), .code("code")])])
        XCTAssertEqual(longDoc.blocks, [.paragraph([.text(prefix + "`"), .code("code")])])
    }

    func testUnicodePunctuationFlanking() {
        // Curly quotes (Pi/Pf) and em-dash (Pd) are Unicode punctuation per CommonMark.
        XCTAssertEqual(
            MarkdownDocument(parsing: "a**“hello”**b", options: []).blocks,
            [.paragraph([.text("a**“hello”**b")])]
        )
        XCTAssertEqual(
            MarkdownDocument(parsing: "—**bold**—", options: []).blocks,
            [.paragraph([.text("—"), .strong([.text("bold")]), .text("—")])]
        )
    }

    func testTableEscapedBackslashBeforePipeAndBlockInterruption() {
        let md = """
            | a | b |
            | --- | --- |
            | x\\\\| y |
            # Heading | with pipe
            """
        let doc = MarkdownDocument(parsing: md)
        XCTAssertEqual(doc.blocks.count, 2)
        guard case .table(let table) = doc.blocks[0] else {
            return XCTFail("Expected table")
        }
        XCTAssertEqual(table.rows, [[[.text(#"x\"#)], [.text("y")]]])
        XCTAssertEqual(doc.blocks[1], .heading(level: 1, content: [.text("Heading | with pipe")]))
    }

    func testNestedLinkInsideAttributesDisallowed() {
        let doc = MarkdownDocument(parsing: "[^[[inner](https://a.test)](k)](https://b.test)", options: .attributes)
        // Outer link must not wrap an inner link inside attributes.
        let expected = MarkdownDocument(parsing: "[^[[inner](https://a.test)](k)](https://b.test)", options: [.attributes])
        XCTAssertEqual(doc, expected)
        if case .paragraph(let inlines) = doc.blocks.first {
            for inline in inlines {
                if case .link(_, let label) = inline {
                    XCTAssertFalse(
                        label.contains {
                            if case .attributes = $0 { return true }
                            return false
                        })
                }
            }
        }
    }
}
