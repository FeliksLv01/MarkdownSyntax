import MarkdownSyntax
import XCTest

final class CJKEmphasisTests: XCTestCase {
    private let enabled: MarkdownOptions = [.standard, .cjkFriendlyEmphasis]

    private func check(_ source: String, _ expected: [MarkdownInline], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(MarkdownDocument(parsing: source, options: enabled).blocks, [.paragraph(expected)], source, file: file, line: line)
    }

    func testOptInAndNestedCode() {
        let source = "我按默认的**开发测试包（buildType=106）**尝试了"
        for options: MarkdownOptions in [[], .standard] {
            XCTAssertEqual(MarkdownDocument(parsing: source, options: options).blocks, [.paragraph([.text(source)])])
        }
        check(source, [.text("我按默认的"), .strong([.text("开发测试包（buildType=106）")]), .text("尝试了")])
        check(
            "我按默认的**开发测试包（`buildType=106`）**尝试了，但返回 `release/2.43`，结果是 **0 条**。",
            [
                .text("我按默认的"), .strong([.text("开发测试包（"), .code("buildType=106"), .text("）")]),
                .text("尝试了，但返回 "), .code("release/2.43"), .text("，结果是 "), .strong([.text("0 条")]), .text("。")
            ])
        check("前**`code`**后", [.text("前"), .strong([.code("code")]), .text("后")])
        check("前**[链接](doc)**后", [.text("前"), .strong([.link(.init(url: "doc"), label: [.text("链接")])]), .text("后")])
    }

    func testFlankingOnBothSides() {
        check("あ*(abc)*한", [.text("あ"), .emphasis([.text("(abc)")]), .text("한")])
        check("a**（标题）**b", [.text("a"), .strong([.text("（标题）")]), .text("b")])
        check("中***（标题）***文", [.text("中"), .emphasis([.strong([.text("（标题）")])]), .text("文")])
        for cjk in ["𩸽", "ｶ", "₩", "葛\u{E0100}", "羽\u{FE00}"] {
            check(cjk + "**(abc)**中", [.text(cjk), .strong([.text("(abc)")]), .text("中")])
        }
        check("a**foo”\u{FE01}**b", [.text("a"), .strong([.text("foo”\u{FE01}")]), .text("b")])
        check("字。\u{FE01}_abc._", [.text("字。\u{FE01}"), .emphasis([.text("abc.")])])
    }

    func testPreservesNonCJKAndWhitespaceRules() {
        for source in [
            "a**(abc)**b", "a**foo😀**b", "a**foo‼\u{FE0E}**b", "a**foo”\u{FE00}**b", "葛\u{FE0F}**(abc)**中",
            "中__（标题）__文", "中_标题_文", "中** （标题）**文", "中**（标题）　**文", "中~（标题）~文"
        ] {
            check(source, [.text(source)])
        }
        check(#"中\*\*（标题）\*\*文"#, [.text("中**（标题）**文")])
        check("`中**（标题）**文`", [.code("中**（标题）**文")])
        let quotes = "中\"（标题）\"文 '中' 后"
        XCTAssertEqual(MarkdownDocument(parsing: quotes, options: enabled), MarkdownDocument(parsing: quotes))
    }

    func testStrikethroughRequiresItsOwnOptions() {
        let source = "中~~(abc)~~文"
        check(source, [.text("中"), .strikethrough([.text("(abc)")]), .text("文")])
        XCTAssertEqual(MarkdownDocument(parsing: source, options: .cjkFriendlyEmphasis).blocks, [.paragraph([.text(source)])])
        let options: MarkdownOptions = [.cjkFriendlyEmphasis, .strikethrough, .singleTilde]
        XCTAssertEqual(MarkdownDocument(parsing: "中~(abc)~文", options: options).blocks, [.paragraph([.text("中"), .strikethrough([.text("(abc)")]), .text("文")])])
    }

    func testStreamingAndSourceRanges() throws {
        let source = "前文\n\n我按默认的**开发测试包（`buildType=106`）**尝试了"
        let mapped: MarkdownOptions = [enabled, .sourceRanges]
        for options: MarkdownOptions in [.cjkFriendlyEmphasis, enabled, mapped] {
            var stream = MarkdownStream(options: options)
            var doc = MarkdownDocument()
            var prefix = ""
            for scalar in source.unicodeScalars {
                let chunk = String(scalar)
                prefix += chunk
                stream.append(chunk).apply(to: &doc)
                XCTAssertEqual(doc, MarkdownDocument(parsing: prefix, options: options), prefix)
            }
            if options == mapped {
                let map = try XCTUnwrap(doc.sourceMap)
                let tokens = map.spans.filter { $0.kind == .strong || $0.kind == .codeSpan }.map {
                    String(decoding: Array(source.utf8)[$0.utf8Range], as: UTF8.self)
                }
                XCTAssertEqual(tokens, ["**开发测试包（`buildType=106`）**", "`buildType=106`"])
            }
        }
    }
}
