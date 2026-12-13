# MarkdownSyntax

[![Swift CI](https://github.com/FeliksLv01/MarkdownSyntax/actions/workflows/test.yml/badge.svg?branch=main)](https://github.com/FeliksLv01/MarkdownSyntax/actions/workflows/test.yml)

[English](README.md) · 简体中文   |   [DocC](https://felikslv01.github.io/MarkdownSyntax/documentation/markdownsyntax/) · [中文文档](https://felikslv01.github.io/MarkdownSyntax/documentation/markdownsyntax/chineseguide/) · [使用指南](Docs/Guide.zh-CN.md) · [运行示例](Examples/Sources/Inspect/main.swift) · [Benchmark](Benchmarks/README.zh-CN.md) · [兼容性](Compatibility/README.zh-CN.md)

MarkdownSyntax 是用纯 Swift 编写的 Markdown 解析器。你可以一次解析整篇文档，也可以随文本到达逐段追加，得到相同的类型化语法树。

- **只依赖 Foundation**，无需第三方包、C 模块或 UI 框架。
- **语法扩展**涵盖表格、任务列表、删除线和 LaTeX 行内及块级公式。
- **流式更新**返回需要替换的起始块索引和后续内容，应用可以复用稳定的前缀。

## 快速体验

[Inspect 示例](Examples/Sources/Inspect/main.swift)默认模拟五次追加，并校验最终快照与全文解析结果一致。传入 UTF-8 文件路径即可解析自己的文档。

```sh
git clone https://github.com/FeliksLv01/MarkdownSyntax.git
cd MarkdownSyntax
swift run --package-path Examples Inspect
swift run --package-path Examples Inspect README.zh-CN.md
```

## 通过 Swift Package Manager 安装

请在 Xcode 的 **File → Add Package Dependencies** 中输入仓库地址，选择 `0.1.0` 起的 0.1 系列版本和 `MarkdownSyntax` 产品。使用 `Package.swift` 时，分别在包和目标的依赖列表中加入以下条目。

```swift
// Package.dependencies
.package(url: "https://github.com/FeliksLv01/MarkdownSyntax.git", .upToNextMinor(from: "0.1.0"))

// Target.dependencies
.product(name: "MarkdownSyntax", package: "MarkdownSyntax")
```

本地开发可使用路径依赖，参见[示例清单](Examples/Package.swift)。

SwiftPM 会下载仓库源码，应用只链接 `MarkdownSyntax` 库。`Benchmarks` 和 `Compatibility` 是独立的开发工具，不会编入应用。需要精简源码包时，在仓库根目录运行 `Scripts/archive.sh`，生成的 `.build/MarkdownSyntax.zip` 仅包含库清单和 Swift 源码。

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

## 流式追加

```swift
import MarkdownSyntax

var stream = MarkdownStream()
var snapshot = MarkdownDocument()
let chunks = ["# Notes\n\n", "[Read more][id]\n\n", "[id]: https://example.org"]

for chunk in chunks {
    let update = stream.append(chunk)
    update.apply(to: &snapshot)
}
assert(snapshot == MarkdownDocument(parsing: chunks.joined()))
```

最后一段补上链接定义，第二个块随之更新，标题可以复用。请按顺序将每次更新应用到同一份快照。参见[流式更新指南](Docs/Guide.zh-CN.md#应用流式更新)。

## 性能基线

解析 **1 MiB 混合文档**时，MarkdownSyntax 在 iPhone 12 上耗时 **29.79 ms**，在 Mac M4 上耗时 **16.38 ms**。相同输入下，吞吐量分别是 swift-markdown 0.9.0 的 **6.75 倍**和 **5.81 倍**。文档包含中英文段落、嵌套列表、表格、任务、链接和代码。

两台设备均使用 Release 单线程测试，每组预热 4 次后取 30 次的中位数。计时包含语法树构建和释放，不含排版和渲染。两者的语法树元数据不同，官方库没有对应的公式节点。[测试方法与复现步骤](Benchmarks/README.zh-CN.md)

### iPhone 12 · A14 · iOS 27.2.1

| 输入 | MarkdownSyntax | swift-markdown 0.9.0 | 吞吐量比值 |
| --- | ---: | ---: | ---: |
| 64 KiB 混合文档 | 1.77 ms | 11.66 ms | 6.59× |
| 256 KiB 混合文档 | 7.01 ms | 48.02 ms | 6.85× |
| 1 MiB 混合文档 | 29.79 ms | 201.14 ms | 6.75× |
| 4 MiB 混合文档 | 123.69 ms | 870.52 ms | 7.04× |
| CommonMark 规范全文 | 3.75 ms | 12.32 ms | 3.29× |
| 1 MiB 单段纯文本 | 2.27 ms | 2.97 ms | 1.31× |
| 1 MiB 末尾加粗 | 2.18 ms | 3.10 ms | 1.42× |
| 1 MiB 末尾链接 | 2.24 ms | 3.28 ms | 1.46× |
| 1 MiB 末尾行内代码 | 2.19 ms | 3.03 ms | 1.38× |
| 256 KiB 密集行内语法 | 15.80 ms | 84.84 ms | 5.37× |
| 256 KiB LaTeX | 6.09 ms | — | — |

### Mac · Apple M4 · macOS 27.2.1

| 输入 | MarkdownSyntax | swift-markdown 0.9.0 | 吞吐量比值 |
| --- | ---: | ---: | ---: |
| 64 KiB 混合文档 | 0.97 ms | 5.71 ms | 5.86× |
| 256 KiB 混合文档 | 4.13 ms | 23.56 ms | 5.71× |
| 1 MiB 混合文档 | 16.38 ms | 95.20 ms | 5.81× |
| 4 MiB 混合文档 | 67.59 ms | 391.35 ms | 5.79× |
| CommonMark 规范全文 | 1.95 ms | 5.40 ms | 2.77× |
| 1 MiB 单段纯文本 | 1.25 ms | 1.46 ms | 1.17× |
| 1 MiB 末尾加粗 | 1.24 ms | 1.44 ms | 1.17× |
| 1 MiB 末尾链接 | 1.24 ms | 1.46 ms | 1.18× |
| 1 MiB 末尾行内代码 | 1.26 ms | 1.47 ms | 1.17× |
| 256 KiB 密集行内语法 | 7.77 ms | 35.98 ms | 4.63× |
| 256 KiB LaTeX | 3.21 ms | — | — |

### Mac 上的专项和流式测试

[专项测试](Benchmarks/README.zh-CN.md#解析器专项测试)单独测量自动链接、行内 HTML、多行段落和未配对的强调标记。

[流式基准](Benchmarks/README.zh-CN.md#流式解析)按每批 64 个字符测量从首次追加到最终快照的总耗时。单段长纯文本的 3,328 次更新合计 8.73 ms，标题、任务和公式混排的 976 次更新合计 3.40 ms。

## 项目状态与测试

API 仍在实验阶段。已在 macOS、Linux 和 iOS 模拟器运行原生测试，已验证 iOS、Mac Catalyst、tvOS、watchOS 和 visionOS 构建。CI 持续检查 macOS 和 Linux。

[兼容性测试](Compatibility/README.zh-CN.md)覆盖 670 个 CommonMark 样例，并通过适配层运行 300 项上游 Swift 测试。公开 API 使用独立节点类型，暂未提供源码范围和格式化器。

```sh
swift test
swift test -c release
```

反馈解析问题时，请附最小输入、解析选项、预期和实际语法树。提交性能改动时，请附机器型号、工具链版本和基准测试结果。
