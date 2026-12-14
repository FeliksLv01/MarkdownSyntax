import MarkdownSyntax
import XCTest

final class SourceMapTests: XCTestCase {
    private func slice(_ range: Range<Int>, in source: String) -> String {
        guard let strRange = MarkdownSourceMap.stringRange(range, in: source) else {
            XCTFail("Invalid UTF-8 range \(range) for source length \(source.utf8.count)")
            return ""
        }
        return String(source[strRange])
    }

    func testDisabledByDefault() {
        let doc = MarkdownDocument(parsing: "# Title\n\nHello **world**.")
        XCTAssertNil(doc.sourceMap)
    }

    func testBlockAndInlineRangesWithUnicode() {
        let source = """
            # 中文标题

            段落包含 **加粗**、*斜体*、`code`、[链接](https://example.org) 与 \\(E=mc^2\\)。

            ```swift
            let x = 1
            ```

            - item 1
            - item 2
            """
        let doc = MarkdownDocument(parsing: source, options: [.standard, .sourceRanges])
        guard let map = doc.sourceMap else { return XCTFail("Expected sourceMap") }

        XCTAssertEqual(map.blockRanges.count, doc.blocks.count)
        XCTAssertEqual(slice(map.blockRanges[0], in: source), "# 中文标题")
        XCTAssertEqual(slice(map.blockRanges[1], in: source), "段落包含 **加粗**、*斜体*、`code`、[链接](https://example.org) 与 \\(E=mc^2\\)。")
        XCTAssertEqual(slice(map.blockRanges[2], in: source), "```swift\nlet x = 1\n```")
        XCTAssertEqual(slice(map.blockRanges[3], in: source), "- item 1\n- item 2")

        // Verify inline spans map back to exact source tokens.
        let inlineSpans = map.spans.filter { span in
            switch span.kind {
            case .strong, .emphasis, .codeSpan, .link, .inlineMath: return true
            default: return false
            }
        }
        let slices = inlineSpans.map { ($0.kind, slice($0.utf8Range, in: source)) }
        XCTAssertEqual(slices.count, 5)
        XCTAssertEqual(slices[0].0, .strong)
        XCTAssertEqual(slices[0].1, "**加粗**")
        XCTAssertEqual(slices[1].0, .emphasis)
        XCTAssertEqual(slices[1].1, "*斜体*")
        XCTAssertEqual(slices[2].0, .codeSpan)
        XCTAssertEqual(slices[2].1, "`code`")
        XCTAssertEqual(slices[3].0, .link)
        XCTAssertEqual(slices[3].1, "[链接](https://example.org)")
        XCTAssertEqual(slices[4].0, .inlineMath)
        XCTAssertEqual(slices[4].1, "\\(E=mc^2\\)")

        // Binary search block lookup.
        XCTAssertEqual(map.blockIndex(atUTF8Offset: 0), 0)
        XCTAssertEqual(map.blockIndex(atUTF8Offset: map.blockRanges[2].lowerBound), 2)
        XCTAssertEqual(map.blockIndex(atUTF8Offset: map.blockRanges[3].upperBound - 1), 3)
        XCTAssertNil(map.blockIndex(atUTF8Offset: source.utf8.count))
    }

    func testNestedEmphasisAndMultilineParagraph() {
        let source = "First ***both***\nsecond ~~del~~ line."
        let doc = MarkdownDocument(parsing: source, options: [.standard, .sourceRanges])
        guard let map = doc.sourceMap else { return XCTFail("Expected sourceMap") }

        XCTAssertEqual(map.blockRanges.count, 1)
        XCTAssertEqual(slice(map.blockRanges[0], in: source), source)

        let em = map.spans.first { $0.kind == .emphasis }
        let strong = map.spans.first { $0.kind == .strong }
        let del = map.spans.first { $0.kind == .strikethrough }
        XCTAssertEqual(em.map { slice($0.utf8Range, in: source) }, "***both***")
        XCTAssertEqual(strong.map { slice($0.utf8Range, in: source) }, "**both**")
        XCTAssertEqual(del.map { slice($0.utf8Range, in: source) }, "~~del~~")
    }

    func testCRLFAndTabsMapBackToOriginalBytes() {
        let source = "# Head\r\n\r\n\tcode\r\n\r\nHello **world**!\r\n"
        let doc = MarkdownDocument(parsing: source, options: [.standard, .sourceRanges])
        guard let map = doc.sourceMap else { return XCTFail("Expected sourceMap") }

        XCTAssertEqual(map.blockRanges.count, 3)
        XCTAssertEqual(slice(map.blockRanges[0], in: source), "# Head")
        XCTAssertEqual(slice(map.blockRanges[1], in: source), "\tcode")
        XCTAssertEqual(slice(map.blockRanges[2], in: source), "Hello **world**!")
        let strong = map.spans.first { $0.kind == .strong }
        XCTAssertEqual(strong.map { slice($0.utf8Range, in: source) }, "**world**")
    }

    func testStreamSourceMapMatchesFullParse() {
        let chunks = [
            "# Intro\n\nPlain prefix without brackets.\n\n",
            "Read [guide][id] and **bold**.\n\n",
            "```swift\nprint(1)\n```\n\n",
            "[id]: https://example.org\n"
        ]
        let full = chunks.joined()
        let options: MarkdownOptions = [.standard, .sourceRanges]
        var stream = MarkdownStream(options: options)
        var snapshot = MarkdownDocument()
        for chunk in chunks {
            stream.append(chunk).apply(to: &snapshot)
        }
        let expected = MarkdownDocument(parsing: full, options: options)
        XCTAssertEqual(snapshot.blocks, expected.blocks)
        XCTAssertEqual(snapshot.sourceMap, expected.sourceMap)
    }
}
