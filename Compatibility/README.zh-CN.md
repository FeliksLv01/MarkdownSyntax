# 上游兼容性测试

[项目首页](../README.zh-CN.md) · [English](README.md) · [原生用例](../Tests/MarkdownSyntaxTests/ConformanceTests.swift)

在 macOS 上准备 Swift 6.2+、Git、tar 和 Python 3，从仓库根目录运行 `bash Compatibility/run.sh`。仅使用主库时无需安装这些测试工具。

`prepare.py` 将 swift-cmark 和 swift-markdown 的 0.9.0 标签导出到 `.build/compatibility`，并核对固定提交号。默认查找同级仓库，缺少时自动克隆。可通过 `SWIFT_CMARK_PATH` 和 `SWIFT_MARKDOWN_PATH` 指定本地仓库。工作区未提交的改动不会进入测试。

## swift-cmark

独立的 Probe 程序调用 MarkdownSyntax 解析输入，再使用测试专用的 HTML 输出与上游预期比较。该输出采用上游的 unsafe 模式，不能用于 HTML 安全过滤。往返测试将语法树写回 Markdown，再次解析，用上游工具规范化 HTML 后比较。

| 用例 | 直接解析 | 往返解析 |
| --- | ---: | ---: |
| CommonMark 规范 | 670 | 670 |
| 回归测试 | 26 | — |
| 智能标点 | 16 | — |
| 扩展语法 | 30 | 30 |
| 完整代码围栏信息 | 4 | 4 |
| 表格样式属性 | 1 | 1 |
| 合计 | 747 | 705 |

扩展用例中有一项标记为 `<IGNORE>`，两轮均要求成功处理，不比较输出。另有 2,125 个实体检查，沿用上游数据、例外项和子串比较规则。失败详情见 `.build/compatibility/failures.json`。

22 项压力用例在独立 Release 进程中运行，沿用上游超时限制。深层嵌套测试启用 `.extendedNesting` 和 128 MiB 栈，macOS 使用工作线程，Linux 使用进程主栈。常规对照测试使用默认栈。另有两项未闭合链接回归测试，输入重复 50,000 次，超时为一秒。

## CommonMark CJK-friendly Amendments

兼容性测试使用[提案项目的共享用例](https://github.com/tats-u/markdown-cjk-friendly/tree/d79439994e465ab32b8d476b02afd6f6501e4711/testcases)，首次运行时将提交 `d794399` 下载到构建缓存。离线运行时，可将 `MARKDOWN_CJK_FRIENDLY_PATH` 指向包含该提交的本地 Git 仓库。测试仅读取已提交的数据，无需安装 Node.js。

- 开启 `.cjkFriendlyEmphasis` 后，6 个 Markdown 文件中的 123 段输入须与上游 micromark 的 HTML 快照一致，覆盖汉字、假名、韩文、符号、增补平面字符、下划线和删除线。
- 对 652 个 CommonMark 示例和 1 份完整的非 CJK GFM 文档，开关前后输出的 HTML 须保持一致。这组检查与上面的 swift-cmark 测试分别运行。失败详情见 `.build/compatibility/failures.json`。

## swift-markdown

运行原版 300 项 XCTest。测试清单以 [Bridge.swift](Bridge.swift) 替代上游 CommonMark 转换器，用加锁的 Swift 计数器替代 CAtomic。适配层将节点转为 RawMarkup，推算源码位置并处理表格跨行跨列。文档模型、遍历器、格式化器、编辑操作、DocC 和 Doxygen 仍由上游实现。结果衡量解析器接入上游后的行为。

## 兼容边界

- **C 接口**　没有 cmark ABI、可变 C 节点、内存分配器、解析回调、原始字节流和非法 UTF-8 输入接口。公开输入类型为 Swift String。
- **原生测试**　未运行 C 版 `api_test` 可执行文件。已移植其中部分解析用例，源码位置、表格跨度和部分选项组合仍有差距。
- **Swift 接口**　独立语法树暂未提供上游内部 API、源码范围、表格跨度、格式化器、编辑器和 DocC 工具。适配层推算的范围存在误差。
- **输出**　主库保留 LaTeX 公式节点，未附带 HTML、XML、man、LaTeX、CommonMark 或纯文本渲染器。
