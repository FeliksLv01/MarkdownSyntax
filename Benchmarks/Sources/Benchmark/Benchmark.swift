import Foundation
import Markdown
import MarkdownSyntax

enum Engine: String {
    case native, nativeAutolinks, upstream, upstreamNoSourcePos

    @inline(never)
    func parse(_ text: String) -> Int {
        switch self {
        case .native: return MarkdownDocument(parsing: text).blocks.count
        case .nativeAutolinks: return MarkdownDocument(parsing: text, options: [.standard, .autolinks]).blocks.count
        case .upstream: return Document(parsing: text).childCount
        case .upstreamNoSourcePos: return Document(parsing: text, options: [.disableSourcePosOpts]).childCount
        }
    }
}

// Generate whole sections before timing so no block is cut mid-syntax.
func repeated(_ section: String, kib: Int) -> String {
    String(repeating: section, count: max(1, kib * 1024 / section.utf8.count))
}

func runBenchmark(specPath: String, focused: Bool = false, emit: (String) -> Void) throws {
    func measure(_ name: String, _ text: String, engines: [Engine] = [.native, .upstream, .upstreamNoSourcePos]) {
        let clock = ContinuousClock()
        var samples = Array(repeating: [Double](), count: engines.count)
        let counts = engines.map { $0.parse(text) }
        for round in 0 ..< 33 {
            for offset in engines.indices {
                let i = (round + offset) % engines.count
                let start = clock.now
                let count = engines[i].parse(text)
                let elapsed = start.duration(to: clock.now).components
                precondition(count == counts[i] && count > 0)
                if round >= 3 {
                    samples[i].append(Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15)
                }
            }
        }
        for i in engines.indices {
            let times = samples[i].sorted()
            let median = (times[14] + times[15]) / 2
            let throughput = Double(text.utf8.count) * 1000 / median / 1048576
            let stats = [median, times[28], throughput].map { String(format: "%.3f", $0) }
            emit(([name, String(text.utf8.count), engines[i].rawValue, String(counts[i])] + stats).joined(separator: ","))
        }
    }

    let article = #"""
        ## 解析器设计与性能

        在客户端展示 **Markdown** 时，先解析段落和列表，再处理 *emphasis*、`inline code` 和 [链接](https://example.org/doc)。This paragraph mixes English and 中文，包含 &amp; 和 ~~删除线~~。

        > A block quote with **nested** content.
        > 第二行补充说明。

        - [x] 读取输入
        - [ ] 检查结果
          - 遍历子节点

        | 模块 | 进度 | 耗时 |
        | :--- | :---: | ---: |
        | Parser | done | 12 ms |
        | Renderer | pending | 4 ms |

        ```swift
        func answer(_ input: Int) -> Int {
            return input * 42
        }
        ```


        """#
    emit("case,bytes,parser,top_level_blocks,median_ms,p95_ms,MiB_per_s")
    if focused {
        // Pin these inputs so an older checkout can be measured with the same harness.
        let prose = repeated("Some short words in a paragraph ", kib: 128)
        measure("autolink-miss", prose + "end.", engines: [.nativeAutolinks])
        measure("autolink-end", prose + "https://example.org", engines: [.nativeAutolinks])
        measure("inline-html", repeated("<b>example</b> ", kib: 128), engines: [.native])
        measure("soft-breaks", repeated("Some short words in a paragraph\n", kib: 128), engines: [.native])
        measure("unmatched", String(repeating: "*a ", count: 256) + repeated("b_ ", kib: 128), engines: [.native])
        return
    }
    let spec = try String(contentsOfFile: specPath, encoding: .utf8)
    for size in [64, 256, 1024, 4096] {
        measure("mixed-\(size)", repeated(article, kib: size))
    }
    measure("spec", spec)
    let paragraph = repeated("长段落中穿插 English words, 数字 123 和常见标点。", kib: 1024)
    measure("one-paragraph", paragraph)
    measure("late-strong", paragraph + "**end**")
    measure("late-link", paragraph + "[end](https://example.org)")
    measure("late-code", paragraph + "`end`")
    measure("inline-heavy", repeated("**粗体** 和 *斜体* [link](https://example.org) `code` ~~old~~ &amp; more\n\n", kib: 256))
    measure(
        "math",
        repeated(
            #"""
            行内公式 \(E=mc^2\) 与独立公式。

            $$
            \int_0^1 x^2 dx = \frac{1}{3}
            $$


            """#, kib: 256), engines: [.native])
}
