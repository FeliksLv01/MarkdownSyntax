import MarkdownSyntax
import XCTest

final class IncrementalTests: XCTestCase {
    @discardableResult
    private func verify(_ chunks: [String], options: MarkdownOptions = .standard) -> [Int] {
        var stream = MarkdownStream(options: options)
        var doc = MarkdownDocument()
        var source = ""
        return chunks.map { chunk in
            source += chunk
            let update = stream.append(chunk)
            XCTAssertLessThanOrEqual(update.replaceFrom, doc.blocks.count)
            update.apply(to: &doc)
            XCTAssertEqual(doc, MarkdownDocument(parsing: source, options: options))
            return update.replaceFrom
        }
    }

    func testReferenceRollbackAndResumption() {
        let starts = verify([
            "# Header\n\nIntro\n\n[text][key]\n\n", "middle\n\n",
            "[key]: https://example.org", " \"title\"\n\n", "Use [key]\n\n", "more"
        ])
        XCTAssertEqual(starts, [0, 3, 2, 2, 4, 5])
    }

    func testDefinitionsBeforeUseAndFirstDefinitionWins() {
        let starts = verify(["[key]: /a\n\n", "[key]\n\n", "[key]: /b\n\n", "[key]"])
        XCTAssertEqual(starts, [0, 0, 1, 1])
        verify(["[a]: /a\n\n", "[b]\n\n", "[b]: /b\n\n", "[a] [b]"])
        verify(["[a]\n\n", "[a]: /a", " invalid", "\n\n", "[a]: /b\n\n"])
    }

    func testCustomAttributeDefinitionChanges() {
        verify(["Intro\n\n", "^[link][id]\n\n", "^[id]: col", "or: red\n\n", "^[x][id]"], options: .attributes)
    }

    func testOpenParagraphCanBecomeAnotherBlock() {
        let prefix = String(repeating: "中文 🐈 text 12. ", count: 512)
        for suffix in ["\n---", "  \nnext", "\n\n# New", "**bold**", "|B\n---|---", "\r\n", "\t\0"] {
            verify(["# Title\n\n" + prefix, "next", " ", "", " ", suffix])
        }
        verify(["A.", ".", ".", " work-", "-", " end", "\n", "==="])
        verify(["a", "  ", " ", "é", "\u{301}", " ", "🐈", "\n\n", "1", ". item"])
        verify(["a.", "..", "-", "-", "end"], options: [])
    }

    func testCopiesAndSnapshotsStayIndependent() {
        var stream = MarkdownStream()
        var first = MarkdownDocument()
        stream.append("A title\n\nA long paragraph").apply(to: &first)
        var fork = stream
        var second = first
        let retained = first
        stream.append(" **one**").apply(to: &first)
        fork.append(" two").apply(to: &second)
        XCTAssertEqual(first, MarkdownDocument(parsing: "A title\n\nA long paragraph **one**"))
        XCTAssertEqual(second, MarkdownDocument(parsing: "A title\n\nA long paragraph two"))
        XCTAssertEqual(retained, MarkdownDocument(parsing: "A title\n\nA long paragraph"))
    }

    func testLargePrefixAndDefinitionInSameChunk() {
        let prefix = String(repeating: "intro\n\n", count: 1024)
        let starts = verify([prefix + "[link][id]\n\n", "[id]: /url\n\n", "next"])
        XCTAssertEqual(starts, [0, 1024, 1025])
    }
}
