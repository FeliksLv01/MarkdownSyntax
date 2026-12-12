# MarkdownSyntax 使用指南

[项目首页](../README.zh-CN.md) · [English](Guide.md) · [Inspect](../Examples/Sources/Inspect/main.swift)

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
| `.autolinks` | 识别正文中的裸链接。 |
| `.footnotes` | 脚注引用和定义。 |
| `.attributes` | 自定义属性，例如 `^[text](color: red)`。 |
| `.inlineOnly` | 跳过块语法，按单个段落解析。 |
| `.preserveWhitespace` | 按行内语法解析，保留文本节点中的空白和换行。 |
| `.extendedNesting` | 放宽嵌套限制。仅在使用大栈专用线程处理可信输入时启用。 |

## 理解节点

`MarkdownDocument.blocks` 是按源码顺序排列的[值类型](../Sources/MarkdownSyntax/Syntax.swift)数组。段落、标题持有行内节点，引用包含块节点。列表项包含子块和可选的 `checked` 状态，普通项为 `nil`，未勾选任务为 `false`。表格每行由单元格组成，每个单元格持有行内节点。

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

依次输出 `0 1`、`1 1`、`0 2`。最后一段把前面的文本变成了链接。`replaceFrom` 是从零开始的顶层块索引，使用 `change.blocks` 替换从此处到末尾的所有块。界面可以复用该索引之前的视图。

每份文档使用独立的流，按顺序将每次更新应用到对应快照一次。未闭合的代码围栏会产生 `isClosed == false` 的代码块，后续更新可以改变它。修改已有内容时，请重新建流或全文解析。

## 解析开销

[BlockReader](../Sources/MarkdownSyntax/BlockReader.swift) 扫描 UTF-8 行，收集定义并识别可复用的前缀。[InlineParser](../Sources/MarkdownSyntax/Inline.swift) 在块解析完成后处理行内内容，因此能解析先引用后定义的链接。[MarkdownStream](../Sources/MarkdownSyntax/MarkdownDocument.swift) 会保留源码字节。尚未结束的长段落和引用定义可能触发全文重解析。若延迟升高，可先合并过于细碎的输入。
