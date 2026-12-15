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

    func testDeepNestedLinksAvoidExponentialBacktracking() {
        for depth in [23, 200] {
            let prefix = String(repeating: "[", count: depth)
            let suffix = String(repeating: "](u)", count: depth)
            let input = prefix + "a" + suffix
            let clock = ContinuousClock()
            var blocks: [MarkdownBlock] = []
            let elapsed = clock.measure {
                blocks = MarkdownDocument(parsing: input).blocks
            }
            XCTAssertLessThan(elapsed, .milliseconds(100))
            XCTAssertEqual(
                blocks,
                [
                    .paragraph([
                        .text(String(repeating: "[", count: depth - 1)),
                        .link(.init(url: "u"), label: [.text("a")]),
                        .text(String(repeating: "](u)", count: depth - 1))
                    ])
                ]
            )
        }
    }

    func testUnclosedInlineMarkersScaleLinearly() {
        let clock = ContinuousClock()
        let cases: [(String, MarkdownOptions)] = [
            (String(repeating: #"\("#, count: 5000), .standard),
            (String(repeating: "[^", count: 5000), .footnotes),
            (String(repeating: "^[a](", count: 5000), .attributes),
            ("[a]: https://example.org\n\n" + String(repeating: "[a][", count: 5000), .standard)
        ]
        for (input, options) in cases {
            let elapsed = clock.measure {
                _ = MarkdownDocument(parsing: input, options: options)
            }
            XCTAssertLessThan(elapsed, .milliseconds(100))
        }
    }

    func testFencedCodePreservesLeadingTabsAndOrderedListTabIndent() {
        let top = "```go\n\tfmt.Println()\n\t\tx\n```"
        XCTAssertEqual(
            MarkdownDocument(parsing: top).blocks,
            [.code(language: "go", source: "\tfmt.Println()\n\t\tx\n", isClosed: true)]
        )
        let quoted = "> ```go\n> \tfmt.Println()\n> ```"
        XCTAssertEqual(
            MarkdownDocument(parsing: quoted).blocks,
            [.quote([.code(language: "go", source: "\tfmt.Println()\n", isClosed: true)])]
        )
        XCTAssertEqual(
            MarkdownDocument(parsing: "1.\t\tcode").blocks,
            [.list(start: 1, items: [.init(blocks: [.code(language: "", source: " code\n", isClosed: true)])])]
        )
    }

    func testInterruptionsRespectSyntaxBoundaries() {
        XCTAssertEqual(
            MarkdownDocument(parsing: "> a\n#hashtag").blocks,
            [.quote([.paragraph([.text("a"), .softBreak, .text("#hashtag")])])]
        )
        XCTAssertEqual(
            MarkdownDocument(parsing: "| a | b |\n| --- | --- |\n| 1 | 2 |\n$$100", options: [.tables]).blocks.count,
            1
        )
        XCTAssertEqual(
            MarkdownDocument(parsing: "> a\n```inline```").blocks,
            [.quote([.paragraph([.text("a"), .softBreak, .code("inline")])])]
        )
        XCTAssertEqual(
            MarkdownDocument(parsing: "para\n* \n1. ").blocks,
            [.paragraph([.text("para"), .softBreak, .text("*"), .softBreak, .text("1.")])]
        )
    }

    func testLazyContinuationStopsAtNonParagraphBlocksAndRejectsSetext() {
        XCTAssertEqual(
            MarkdownDocument(parsing: "> ```\n> code\noutside").blocks,
            [.quote([.code(language: "", source: "code\n", isClosed: false)]), .paragraph([.text("outside")])]
        )
        XCTAssertEqual(
            MarkdownDocument(parsing: "> <!-- comment -->\noutside").blocks,
            [.quote([.html("<!-- comment -->\n")]), .paragraph([.text("outside")])]
        )
        XCTAssertEqual(
            MarkdownDocument(parsing: "> Title\n> ===\noutside").blocks,
            [.quote([.heading(level: 1, content: [.text("Title")])]), .paragraph([.text("outside")])]
        )
        XCTAssertEqual(
            MarkdownDocument(parsing: "- ```\n  code\noutside").blocks,
            [
                .list(start: nil, items: [.init(blocks: [.code(language: "", source: "code\n", isClosed: false)])]),
                .paragraph([.text("outside")])
            ]
        )
        XCTAssertEqual(
            MarkdownDocument(parsing: "> foo\n--", options: []).blocks,
            [.quote([.paragraph([.text("foo"), .softBreak, .text("--")])])]
        )
        XCTAssertEqual(
            MarkdownDocument(parsing: "- foo\n===").blocks,
            [.list(start: nil, items: [.init(blocks: [.paragraph([.text("foo"), .softBreak, .text("===")])])])]
        )
    }

    func testTableEscapedTrailingPipeTaskListTabAndNestedQuotes() {
        let tableDoc = MarkdownDocument(parsing: "| a | b\\|\n| --- | --- |\n| 1 | 2\\|")
        XCTAssertEqual(
            tableDoc.blocks,
            [
                .table(
                    .init(
                        alignments: [.unspecified, .unspecified],
                        header: [[.text("a")], [.text("b|")]],
                        rows: [[[.text("1")], [.text("2|")]]]
                    )
                )
            ]
        )
        XCTAssertEqual(
            MarkdownDocument(parsing: "- [x]\tdone").blocks,
            [.list(start: nil, items: [.init(checked: true, blocks: [.paragraph([.text("done")])])])]
        )
        XCTAssertEqual(
            MarkdownDocument(parsing: "\"outer 'inner' outer\"").blocks,
            [.paragraph([.text("“outer ‘inner’ outer”")])]
        )
        XCTAssertEqual(
            MarkdownDocument(parsing: "\"outer *em* end\"").blocks,
            [.paragraph([.text("“outer "), .emphasis([.text("em")]), .text(" end”")])]
        )
    }

    func testLiteralTabsAfterContainerIndentation() {
        let examples: [(String, MarkdownBlock)] = [
            ("- ```\n  \tx\n  ```", .list(start: nil, items: [.init(blocks: [.code(language: "", source: "\tx\n", isClosed: true)])])),
            ("  ```\n\tfoo\n  ```", .code(language: "", source: "  foo\n", isClosed: true)),
            ("```\n\t```\nx\n```", .code(language: "", source: "\t```\nx\n", isClosed: true)),
            ("\t\tfoo", .code(language: "", source: "\tfoo\n", isClosed: true)),
            ("<pre>\n\tx\n</pre>", .html("<pre>\n\tx\n</pre>\n")),
            ("$$\na\n\tx\n$$", .math("a\n\tx"))
        ]
        for (source, expected) in examples {
            for options: MarkdownOptions in [.standard, [.standard, .sourceRanges]] {
                XCTAssertEqual(MarkdownDocument(parsing: source, options: options).blocks, [expected], source)
            }
        }
    }

    func testDecreasingQuoteDepthAndAlternatingContinuations() throws {
        let source = (0 ... 24).reversed().map { String(repeating: ">", count: $0) + "a" }.joined(separator: "\n")
        let doc = MarkdownDocument(parsing: source, options: [.standard, .sourceRanges])
        let spans = try XCTUnwrap(doc.sourceMap).spans
        XCTAssertEqual(spans.filter { $0.kind == .paragraph }.count, 1)
        XCTAssertEqual(spans.filter { $0.kind == .quote }.count, 24)

        let alternating = String(repeating: "> a\nb\n", count: 2000)
        for input in [alternating, "- a\n" + String(repeating: "  a\nb\n", count: 2000)] {
            let parsed = MarkdownDocument(parsing: input, options: [.standard, .sourceRanges])
            XCTAssertEqual(parsed.blocks.count, 1)
            XCTAssertEqual(parsed.sourceMap?.spans.filter { $0.kind == .paragraph }.count, 1)
        }
        XCTAssertEqual(
            MarkdownDocument(parsing: "> a\n1. ").blocks,
            [.quote([.paragraph([.text("a")])]), .list(start: 1, items: [.init(blocks: [])])]
        )
        XCTAssertEqual(
            MarkdownDocument(parsing: "> a\nb\n> ```\n> code\noutside").blocks.last,
            .paragraph([.text("outside")])
        )
    }

    func testNestedLinkRejectionsPreserveOnlyTheRenderedLink() throws {
        let prefix = String(repeating: "[!x", count: 4000)
        let suffix = String(repeating: "](u)", count: 4000)
        let doc = MarkdownDocument(parsing: prefix + "[a](u)" + suffix, options: [.standard, .sourceRanges])
        XCTAssertEqual(doc.blocks, [.paragraph([.text(prefix), .link(.init(url: "u"), label: [.text("a")]), .text(suffix)])])
        XCTAssertEqual(try XCTUnwrap(doc.sourceMap).spans.filter { $0.kind == .link }.count, 1)

        let pad = String(repeating: "[", count: 100)
        let source = pad + "[![alt [a](inner)](image)](outer)" + String(repeating: "]", count: 100)
        let map = try XCTUnwrap(MarkdownDocument(parsing: source, options: [.standard, .sourceRanges]).sourceMap)
        XCTAssertEqual(map.spans.filter { $0.kind == .link }.count, 2)
        XCTAssertEqual(map.spans.filter { $0.kind == .image }.count, 1)
    }

    func testIndentedBlankLinesSeparateQuotes() {
        let a = MarkdownBlock.paragraph([.text("a")])
        let b = MarkdownBlock.paragraph([.text("b")])
        for blank in ["    ", "\t", "  \t  "] {
            XCTAssertEqual(MarkdownDocument(parsing: "> a\n\(blank)\n> b").blocks, [.quote([a]), .quote([b])])
            XCTAssertEqual(MarkdownDocument(parsing: "> a\n>\(blank)\n> b").blocks, [.quote([a, b])])
        }
    }

    func testIndentedLazyLinesRemainListItemText() {
        for indent in ["    ", "\t"] {
            for text in ["===", "```", "- item", "> b", "*\t*\t*"] {
                let source = "> - a\n" + indent + text
                let paragraph = MarkdownBlock.paragraph([.text("a"), .softBreak, .text(text)])
                let list = MarkdownBlock.list(start: nil, items: [.init(blocks: [paragraph])])
                XCTAssertEqual(MarkdownDocument(parsing: source, options: []).blocks, [.quote([list])], source)
            }
        }
        let heading = MarkdownBlock.heading(level: 1, content: [.text("a")])
        XCTAssertEqual(
            MarkdownDocument(parsing: "> - a\n>     ===").blocks,
            [.quote([.list(start: nil, items: [.init(blocks: [heading])])])]
        )
    }

    func testListContinuationUsesTheLastOpenBlock() {
        let code = MarkdownBlock.code(language: "", source: "code\n", isClosed: true)
        XCTAssertEqual(
            MarkdownDocument(parsing: "-     code\noutside").blocks,
            [.list(start: nil, items: [.init(blocks: [code])]), .paragraph([.text("outside")])]
        )
        let paragraph = MarkdownBlock.paragraph([.text("text"), .softBreak, .text("outside")])
        XCTAssertEqual(
            MarkdownDocument(parsing: "-     code\n\n  text\noutside").blocks,
            [.list(start: nil, items: [.init(loose: true, blocks: [code, paragraph])])]
        )
    }

    func testTabsInIndentedParagraphContinuations() {
        for text in ["*\t*\t*", "1.\tfoo", ">\tbar"] {
            let paragraph = MarkdownBlock.paragraph([.text("a"), .softBreak, .text(text)])
            for options: MarkdownOptions in [[], .sourceRanges] {
                XCTAssertEqual(MarkdownDocument(parsing: "a\n    " + text, options: options).blocks, [paragraph])
                XCTAssertEqual(MarkdownDocument(parsing: "> a\n\t" + text, options: options).blocks, [.quote([paragraph])])
            }
        }
        let nested = MarkdownBlock.list(start: nil, items: [.init(blocks: [.code(language: "", source: "  foo\n", isClosed: true)])])
        XCTAssertEqual(
            MarkdownDocument(parsing: "- a\n    -\t\tfoo").blocks,
            [.list(start: nil, items: [.init(blocks: [.paragraph([.text("a")]), nested])])]
        )
    }

    func testLazyTableHeaderRequiresExplicitDelimiter() {
        XCTAssertEqual(
            MarkdownDocument(parsing: "> a|b\n--|--\nfoo", options: .tables).blocks,
            [.quote([.paragraph([.text("a|b"), .softBreak, .text("--|--"), .softBreak, .text("foo")])])]
        )
        let source = "> a\nb|c\n> ---|---\noutside"
        let doc = MarkdownDocument(parsing: source, options: [.tables, .sourceRanges])
        XCTAssertEqual(doc.blocks.last, .paragraph([.text("outside")]))
        XCTAssertEqual(doc.sourceMap?.spans.filter { $0.kind == .table }.count, 1)
    }

    func testNamedEntitiesWithSharedPrefixesAndMultipleScalars() {
        let doc = MarkdownDocument(parsing: "&copy; &COPY; &NotEqualTilde; &NewLine; &zwnj; &unknown; &copyx;")
        XCTAssertEqual(doc.blocks, [.paragraph([.text("© © \u{2242}\u{338} \n \u{200C} &unknown; &copyx;")])])
    }

    func testLazyLinesPreserveNestedListContext() {
        let first = MarkdownBlock.paragraph([.text("a"), .softBreak, .text("lazy")])
        let second = MarkdownBlock.paragraph([.text("para2"), .softBreak, .text("outside")])
        let loose = MarkdownBlock.list(start: nil, items: [.init(loose: true, blocks: [first, second])])
        let resumed = MarkdownBlock.paragraph([.text("a"), .softBreak, .text("lazy1"), .softBreak, .text("b")])
        let resumedList = MarkdownBlock.list(start: nil, items: [.init(loose: true, blocks: [resumed, second])])
        let fenced = MarkdownBlock.list(
            start: 2,
            items: [
                .init(blocks: [first]),
                .init(blocks: [.code(language: "", source: "code\n", isClosed: false)])
            ])
        let examples: [(String, [MarkdownBlock])] = [
            (">   - a\n    lazy1\n> b\n>\n>     para2\noutside", [.quote([resumedList])]),
            (">   - a\nlazy\n>\n>     para2\noutside", [.quote([loose])]),
            ("> 2. a\nlazy\n> 3. ```\n>    code\noutside", [.quote([fenced]), .paragraph([.text("outside")])]),
            ("> > 2. a\nlazy\n> > 3. ```\n> >    code\noutside", [.quote([.quote([fenced])]), .paragraph([.text("outside")])]),
            ("- 2. a\nlazy\n  3. ```\n     code\noutside", [.list(start: nil, items: [.init(blocks: [fenced])]), .paragraph([.text("outside")])])
        ]
        for (source, expected) in examples {
            let doc = MarkdownDocument(parsing: source, options: [.standard, .sourceRanges])
            XCTAssertEqual(doc.blocks, expected, source)
            XCTAssertEqual(doc.sourceMap?.blockRanges.count, expected.count)
            XCTAssertEqual(doc.sourceMap?.spans.filter { $0.kind == .paragraph }.count, 2)
        }
    }

    func testDeepBracketsIgnoreLinkSyntaxInImageAndAttributeTargets() {
        let padding = "[[[[[[[[x]]]]]]]] " + String(repeating: "prefix ", count: 8)
        let labels = [
            #"![alt](https://example.org "[a](b)")"#,
            "![alt](https://example.org/[a](b))",
            "^[text](value: [a](b))"
        ]
        for label in labels {
            let link = "[" + label + "](https://outer.org)"
            let options: MarkdownOptions = [.attributes, .sourceRanges]
            let plain = MarkdownDocument(parsing: link, options: options)
            guard case .paragraph(let nodes) = plain.blocks.first, case .link(let target, _) = nodes.first else {
                return XCTFail("Expected an outer link for \(label)")
            }
            XCTAssertEqual(target.url, "https://outer.org")
            let source = padding + link
            let doc = MarkdownDocument(parsing: source, options: options)
            XCTAssertEqual(doc.blocks, [.paragraph([.text(padding)] + nodes)], source)
            let links = doc.sourceMap?.spans.filter { $0.kind == .link }
            XCTAssertEqual(links?.map(\.utf8Range), [padding.utf8.count ..< source.utf8.count])
        }

        // A real sibling link after a target still excludes the enclosing link.
        let source = padding + "[![alt](image) [inner](url)](outer)"
        let doc = MarkdownDocument(parsing: source, options: .sourceRanges)
        let links = doc.sourceMap?.spans.filter { $0.kind == .link }
        XCTAssertEqual(links?.count, 1)
        XCTAssertEqual(links?.first?.utf8Range.count, "[inner](url)".utf8.count)
    }

    func testTabAfterNonMarkerRunsStaysLiteral() {
        for text in ["++\tfoo", "--\tbar", "**\tbaz", "*+\tfoo", "-*\tbar"] {
            XCTAssertEqual(MarkdownDocument(parsing: text, options: []).blocks, [.paragraph([.text(text)])])
        }
        XCTAssertEqual(MarkdownDocument(parsing: "**\t*").blocks, [.thematicBreak])
        XCTAssertEqual(
            MarkdownDocument(parsing: "-\titem\n\tnext").blocks,
            [.list(start: nil, items: [.init(blocks: [.paragraph([.text("item"), .softBreak, .text("next")])])])]
        )
    }
}
