import MarkdownSyntax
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

    func testStreamingAdvancesBoundaryWithCRLFAndTabs() {
        let chunks = [
            "# Head\r\n\r\n",
            "```go\r\n\tfmt.Println()\r\n```\r\n\r\n",
            "tail\r\n\r\n",
            "end"
        ]
        var stream = MarkdownStream()
        var document = MarkdownDocument()
        let updates = chunks.map { chunk -> MarkdownStream.Update in
            let update = stream.append(chunk)
            update.apply(to: &document)
            return update
        }
        XCTAssertEqual(updates.map(\.replaceFrom), [0, 0, 1, 2])
        XCTAssertEqual(document, MarkdownDocument(parsing: chunks.joined()))
    }

    func testUpdatingSourceRangesPreservesEarlierSnapshots() {
        let options: MarkdownOptions = [.standard, .sourceRanges]
        let chunks = ["# 标题\n\nhello\tworld\n**bold**", "\n\n> quote\n> *em*", "\n\nend"]
        var stream = MarkdownStream(options: options)
        var snapshot = MarkdownDocument()
        var source = ""
        for (index, chunk) in chunks.enumerated() {
            let previous = snapshot
            let update = stream.append(chunk)
            XCTAssertEqual(update.replaceFrom, index)
            update.apply(to: &snapshot)
            if index > 0 { XCTAssertEqual(previous, MarkdownDocument(parsing: source, options: options)) }
            source += chunk
            XCTAssertEqual(snapshot, MarkdownDocument(parsing: source, options: options))
        }
    }

    func testLineOffsetsInRetainedStreamTail() {
        let chunks = ["[ref]\r\n\r\nstart", "\r\n\r\n\tcode\r\n\r\npara\0", "\tmore\n\n**end**", "\n\n[ref]: /url"]
        for options: MarkdownOptions in [.standard, [.standard, .sourceRanges]] {
            var stream = MarkdownStream(options: options)
            var snapshot = MarkdownDocument()
            var source = ""
            var starts = [Int]()
            for chunk in chunks {
                source += chunk
                let update = stream.append(chunk)
                starts.append(update.replaceFrom)
                update.apply(to: &snapshot)
                XCTAssertEqual(snapshot, MarkdownDocument(parsing: source, options: options))
            }
            XCTAssertEqual(starts, [0, 1, 2, 0])
        }
    }

    func testNormalizedInputAtEveryChunkBoundary() {
        let cases = [
            "<pre>\n```\n</pre>\n\n\tx\n",
            "before\r\n\r\n```go\r\n\tcode\r\n```\r\n\r\nafter",
            "a\r\n\r\n[ref]\r\n\r\n[ref]: /url\r\n\r\n# end\r\n\r\nx\t123",
            "a\r\rb\r\r\tcode\r\rc\0d\r\r**end**",
            "a\tb\n\nfirst\nsecond\n===\n\n> - x\n\t*\t*\t*\n\nend",
            "a\tb\r\n\r\n1.\titem\r\n\r\nend"
        ]
        for options: MarkdownOptions in [.standard, [.standard, .sourceRanges]] {
            for input in cases {
                let expected = MarkdownDocument(parsing: input, options: options)
                for cut in 1 ..< input.utf8.count {
                    var stream = MarkdownStream(options: options)
                    var doc = MarkdownDocument()
                    stream.append(String(decoding: input.utf8.prefix(cut), as: UTF8.self)).apply(to: &doc)
                    stream.append(String(decoding: input.utf8.dropFirst(cut), as: UTF8.self)).apply(to: &doc)
                    XCTAssertEqual(doc, expected, "cut = \(cut)")
                }
            }
        }
    }
}
