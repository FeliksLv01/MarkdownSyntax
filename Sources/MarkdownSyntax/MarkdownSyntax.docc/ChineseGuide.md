# 简体中文使用指南

使用 MarkdownSyntax 解析整篇文档、遍历语法树，或随文本到达逐段更新快照。

## 安装和快速体验

使用 Swift 6.0 或以上版本，在 Xcode 中添加 [MarkdownSyntax](https://github.com/FeliksLv01/MarkdownSyntax) 的 0.2 系列版本（从 0.2.2 开始），选择 MarkdownSyntax 产品。也可以参照[中文 README](https://github.com/FeliksLv01/MarkdownSyntax/blob/main/README.zh-CN.md) 配置 Swift Package Manager。

``MarkdownDocument`` 保存完整语法树。向 ``MarkdownStream`` 追加文本时，每次更新都可以应用到同一份文档快照。

## 选择语法选项

显式传入的选项会替换默认值。想多开启一项功能时，从 `.standard` 开始添加。传入 `[]` 可使用 CommonMark 基础语法。

```swift
import MarkdownSyntax

let source = "~~old~~"
let plain = MarkdownDocument(parsing: source, options: [])
let extended = MarkdownDocument(parsing: source, options: [.standard, .footnotes])
assert(plain.blocks == [.paragraph([.text("~~old~~")])])
assert(extended.blocks == [.paragraph([.strikethrough([.text("old")])])])
```

| 选项 | 行为 |
| --- | --- |
| `.standard` | 包含以下六项。 |
| `.smart` | 转换引号、破折号和省略号。 |
| `.tables` | 管道表格和列对齐。 |
| `.tasks` | 解析列表项的勾选状态。 |
| `.strikethrough` | 双波浪线删除线。额外启用 `.singleTilde` 可识别单波浪线。 |
| `.symbols` | 双反引号包裹的符号链接。 |
| `.math` | 行内与块级 LaTeX。 |
| `.cjkFriendlyEmphasis` | 按 CJK 标点规则识别强调、加粗和已启用的删除线。 |
| `.autolinks` | 识别正文中的裸链接。 |
| `.footnotes` | 脚注引用和定义。 |
| `.attributes` | 自定义属性，例如 `^[text](color: red)`。 |
| `.inlineOnly` | 跳过块语法，按单个段落解析。 |
| `.preserveWhitespace` | 按行内语法解析，保留文本节点中的空白和换行。 |
| `.extendedNesting` | 放宽嵌套限制。仅在使用大栈专用线程处理可信输入时启用。 |

传入 `[.standard, .cjkFriendlyEmphasis]` 可启用 [CJK-friendly 扩展](https://github.com/tats-u/markdown-cjk-friendly/blob/d79439994e465ab32b8d476b02afd6f6501e4711/specification.md)。例如，`前**（标题）**后` 中的“（标题）”会加粗，括号内也可以包含行内代码。下划线仍受词内强调限制。

## 理解节点

`MarkdownDocument.blocks` 是按源码顺序排列的``MarkdownBlock`` 值数组。段落、标题持有行内节点，引用包含块节点。列表项包含子块和可选的 `checked` 状态，普通项为 `nil`，未勾选任务为 `false`。表格每行由单元格组成，每个单元格持有行内节点。

建议使用 Swift 原始字符串书写 LaTeX。行内公式用 `\(...\)`，独立的块级公式用 `$$...$$` 或 `\[...\]`。公式节点只保存正文，单个美元符号保留为文本。代码片段和围栏内的公式保持原样。

```swift
import MarkdownSyntax

let math = MarkdownDocument(parsing: #"""
\(x^2\)

\[y^2\]
"""#)
assert(math.blocks == [.paragraph([.math("x^2")]), .math("y^2")])
```

## 提取嵌套链接

遍历器按源码顺序访问节点。重写 `visit` 后调用 `descend(into:)` 继续访问子节点。提前返回可以跳过整个子树，例如图片的替代文本。

```swift
import MarkdownSyntax

struct Links: MarkdownWalker {
    var urls: [String] = []

    mutating func visit(_ inline: MarkdownInline) {
        if case .image = inline { return }
        if case let .link(target, _) = inline { urls.append(target.url) }
        descend(into: inline)
    }
}

var links = Links()
links.walk(MarkdownDocument(parsing: "> **[Example](https://example.org)**"))
assert(links.urls == ["https://example.org"])
```

打开链接前请校验 URL 协议，渲染外部文档中的原始 HTML 前请先做安全过滤。

## 应用流式更新

```swift
import MarkdownSyntax

let chunks = ["# Notes\n\n", "[read][id]\n\n", "[id]: https://example.org"]
var stream = MarkdownStream()
var snapshot = MarkdownDocument()
for chunk in chunks {
    let change = stream.append(chunk)
    print(change.replaceFrom, change.blocks.count)
    change.apply(to: &snapshot)
}
assert(snapshot == MarkdownDocument(parsing: chunks.joined()))
```

依次输出 `0 1`、`1 1`、`1 1`。最后一段解析出第二个块中的链接，标题保持不变。`replaceFrom` 是从零开始的顶层块索引，使用 `change.blocks` 替换从此处到末尾的所有块。界面可以复用该索引之前的视图。

每份文档使用独立的流，按顺序将每次更新应用到对应快照一次。未闭合的代码围栏会产生 `isClosed == false` 的代码块，后续更新可以改变它。修改已有内容时，请重新建流或全文解析。

## 解析开销

`BlockReader` 扫描 UTF-8 行，收集定义并识别可复用的前缀。`InlineParser` 在块解析完成后处理行内内容，因此能解析先引用后定义的链接。``MarkdownStream`` 可以丢弃首个潜在引用块之前已稳定的源码。只有到达安全的空行边界后才缓存定义。新定义可能导致保留的后半段重新解析，即使其中部分链接与新定义无关。

使用 `.standard` 或 `[]` 时，简单的单行段落可以只扫描新增文本。加上 `.cjkFriendlyEmphasis` 后仍可使用这项优化。流会暂存行尾空格，以便后续识别硬换行。出现语法标记或换行时可能重新解析当前段落。快照仍返回整个变动块，共享字符串在追加时可能发生复制，因此每次追加的耗时并非恒定。

[流式基准](https://github.com/FeliksLv01/MarkdownSyntax/blob/main/Benchmarks/README.zh-CN.md#流式解析)记录了整篇回放耗时、累计返回的块数和进程内存。
