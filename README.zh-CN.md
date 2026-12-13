# MarkdownSyntax

[English](README.md) · 简体中文   |   [使用指南](Docs/Guide.zh-CN.md) · [运行示例](Examples/Sources/Inspect/main.swift) · [Benchmark](Benchmarks/README.zh-CN.md) · [兼容性](Compatibility/README.zh-CN.md)

纯 Swift Markdown 解析器，适用于客户端、命令行工具和服务端。可以一次解析整篇文档，也可以随文本到达逐段追加，两种方式使用同一套语法树。

- **Swift 6.0+** 除标准库外只依赖 Foundation。没有第三方包、C 语言模块或 UI 依赖。
- **结构化节点** 覆盖标题、列表、表格、任务、链接、代码和 LaTeX 公式。
- **流式追加** 每次返回需要替换的起始块索引和新内容。

## 快速体验

在仓库根目录运行 [Inspect 示例](Examples/Sources/Inspect/main.swift)。第一条命令模拟五次追加，校验结果与全文解析一致。第二条命令读取 UTF-8 文件，可以换成你自己的路径。

```sh
swift run --package-path Examples Inspect
swift run --package-path Examples Inspect README.zh-CN.md
```

## 通过 Swift Package Manager 安装

将仓库放在项目同级目录。在 Package.swift 中添加本地依赖，再将产品加入使用它的 target。[示例清单](Examples/Package.swift) 展示了仓库内使用上级目录路径的完整写法。

```swift
// Package.dependencies
.package(path: "../MarkdownSyntax")

// Target.dependencies
.product(name: "MarkdownSyntax", package: "MarkdownSyntax")
```

## 读取语法树

```swift
import MarkdownSyntax

let document = MarkdownDocument(parsing: #"""
# Physics

Energy is \(E = mc^2\).

$$
F = ma
$$
"""#)

for block in document.blocks {
    switch block {
    case .heading(let level, _): print("H\(level)")
    case .math(let formula): print(formula)
    default: break
    }
}
```

输出为 `H1` 和 `F = ma`。段落中的行内公式保存在 `MarkdownInline.math` 中。要提取嵌套内容里的公式和链接，参见[遍历示例](Docs/Guide.zh-CN.md)。渲染由应用负责。

## 性能基线

在 Apple M4 上解析 **1 MiB 混合文档**，MarkdownSyntax 耗时 **16.53 ms**，swift-markdown 0.9.0 耗时 **98.05 ms**。文档包含中英文段落、嵌套列表、表格、任务、链接和代码。解析 1 MiB 单段纯文本时，两者的耗时分别为 1.28 ms 和 1.51 ms。

| 输入 | MarkdownSyntax | swift-markdown 0.9.0 | 吞吐量比值¹ |
| --- | ---: | ---: | ---: |
| 64 KiB 混合文档 | 1.01 ms | 5.96 ms | 5.88× |
| 256 KiB 混合文档 | 4.10 ms | 24.09 ms | 5.88× |
| 1 MiB 混合文档 | 16.53 ms | 98.05 ms | 5.93× |
| 4 MiB 混合文档 | 66.81 ms | 390.86 ms | 5.85× |
| CommonMark 规范全文 | 1.87 ms | 5.34 ms | 2.85× |
| 1 MiB 单段纯文本 | 1.28 ms | 1.51 ms | 1.18× |
| 1 MiB 末尾加粗 | 1.34 ms | 1.56 ms | 1.17× |
| 1 MiB 末尾链接 | 1.25 ms | 1.46 ms | 1.17× |
| 1 MiB 末尾行内代码 | 1.21 ms | 1.43 ms | 1.18× |
| 256 KiB 密集行内语法 | 7.70 ms | 35.52 ms | 4.61× |
| 256 KiB LaTeX | 3.05 ms | — | — |

¹ 比值为 MarkdownSyntax 吞吐量除以 swift-markdown 吞吐量。环境为 macOS 27.2.1、Swift 6.4.2、Release 单线程，预热 4 次后取 30 次的中位数。计时包括各自语法树的构建和释放，两者的元数据不同。官方库没有对应的公式节点。参见[测试方法](Benchmarks/README.zh-CN.md)和[含 P95 的 CSV](Benchmarks/macos-m4.csv)。

[专项测试](Benchmarks/README.zh-CN.md#解析器专项测试)单独测量自动链接、行内 HTML、多行段落和未配对的强调标记。

[流式基准](Benchmarks/README.zh-CN.md#流式解析)按每批 64 个字符测量从首次追加到最终快照的总耗时。单段长纯文本的 3,328 次更新合计 8.73 ms，标题、任务和公式混排的 976 次更新合计 3.40 ms。

## 项目状态与测试

API 仍在实验阶段。已在 macOS、Linux 和 iOS 模拟器运行原生测试，已验证 iOS、Mac Catalyst、tvOS、watchOS 和 visionOS 构建。CI 持续检查 macOS 和 Linux。

[兼容性测试](Compatibility/README.zh-CN.md)覆盖 670 个 CommonMark 样例，并通过适配层运行 300 项上游 Swift 测试。公开 API 使用独立节点类型，暂未提供源码范围和格式化器。

```sh
swift test
swift test -c release
```

反馈解析问题时，请附最小输入、解析选项、预期和实际语法树。提交性能改动时，请附机器型号、工具链版本和基准测试 CSV。
