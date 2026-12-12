# 全文解析性能测试

[项目首页](../README.zh-CN.md) · [English](README.md) · [原始结果](macos-m4.csv)

在 macOS 13 或更高版本上准备 Swift 6.2+、Python 3、Git 和 tar。从仓库根目录执行以下命令。

```sh
Benchmarks/run.sh > /tmp/markdown.csv
```

脚本优先从同级仓库导出 swift-markdown 和 swift-cmark 的 0.9.0 标签，缺少仓库时会下载源码。它会校验提交号，以本地依赖模式编译原版上游代码。基准工程与兼容性适配层分别构建，主库的依赖保持不变。

## 如何读结果

- 每次传入相同的内存字符串，计时覆盖完整解析、读取顶层块数量和释放语法树。生成输入、文件读写、渲染和流式更新不计入耗时。
- 单线程 Release 模式下，每组预热 4 次，再轮换顺序测量 30 次。中位数取排序后第 15、16 个值的均值，P95 取第 29 个值。吞吐量根据 UTF-8 字节数和中位耗时计算。
- `native` 和 `upstream` 使用各自默认配置，`upstreamNoSourcePos` 额外设置官方的 `.disableSourcePosOpts`。两个库生成的语法树和元数据不同。顶层块数量只能做初步检查，不能证明语义一致。结果反映公开 API 的总开销，无法单独衡量底层 C 解析器。
- `mixed` 重复中英文混排的完整章节，含标题、引用、任务、嵌套列表、表格、代码围栏和行内标记，大小向下取整到完整章节。`spec` 将上游 `test/spec.txt` 作为一整篇文档解析。`one-paragraph` 重复中英文纯文本至约 1 MiB。`late-strong`、`late-link` 和 `late-code` 分别在这段文本末尾追加加粗、链接和行内代码，用于检查解析器是否重复扫描前文。`inline-heavy` 重复行内标记密集的短段落。`math` 仅测 MarkdownSyntax，官方库缺少对应的公式节点。

[基线数据](macos-m4.csv)来自 Apple M4、macOS 27.2.1 arm64、Apple Swift 6.4.2 和 MarkdownSyntax 提交 `90b0d68`。比较改动前后的结果时，请保持机器和电源设置一致。
