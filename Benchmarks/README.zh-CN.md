# 全文解析性能测试

[项目首页](../README.zh-CN.md) · [English](README.md)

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

[全文测试结果](../README.zh-CN.md#性能基线)测于 2026-12-13。Mac 使用 Apple M4、macOS 27.2.1、Swift 6.4.2 和提交 `72c3baf`。iPhone 12 真机使用 A14、iOS 27.2.1 和提交 `4a1c077`，低电量模式关闭，测试开始和结束时热状态正常。比较不同版本时请保持设备和电源设置一致。

## iPhone 真机测试

准备 Xcode、XcodeGen 和 xcbeautify，在 Xcode 中配置开发团队。连接并解锁已开启开发者模式的 iPhone（iOS 17+），用自己的设备标识、团队 ID 和唯一的应用标识替换示例值。

```sh
xcrun devicectl list devices
export DEVICE_ID="your-device-id"
export DEVELOPMENT_TEAM="your-team-id"
export BUNDLE_ID="com.example.PhoneBench"
Benchmarks/run.sh --ios > /tmp/iphone.csv
```

脚本会生成临时 Xcode 工程，安装并启动 Release 应用。请保持应用在前台，直到显示 “Benchmark complete”。脚本将本次结果导出到本地。真机和 Mac 共用[输入与计时代码](Sources/Benchmark/Benchmark.swift)。

## 解析器专项测试

运行 `Benchmarks/run.sh --focused` 可测量五种约 128 KiB 的合成输入。这里比较 MarkdownSyntax 自身的两个版本。仅前两项在 `.standard` 的基础上额外启用 `.autolinks`。

| 输入 | 4bb80b1 | f018535 | 加速比 |
| --- | ---: | ---: | ---: |
| 普通英文段落，仅结尾有句号 | 39.456 ms | 0.652 ms | 60.52× |
| 普通英文段落，仅结尾有一个网址 | 39.019 ms | 0.623 ms | 62.63× |
| 重复行内 HTML 标签 | 36.402 ms | 1.219 ms | 29.86× |
| 带大量软换行的单段正文 | 1.236 ms | 0.829 ms | 1.49× |
| 未配对的强调标记 | 6.461 ms | 3.142 ms | 2.06× |

在 Apple M4 上，两个版本使用相同的 Release 测试程序，表中取三轮中位数的中位数。复测旧版本时保留当前基准代码，仅替换库源码。自动链接用例主要测量排除大量无效候选的成本，表中的加速比只适用于对应输入。

## 流式解析

在 macOS 上运行 `Benchmarks/run.sh --stream 64`。参数指定每批的 Swift Character 数量。每次计时覆盖**整篇文档的追加和快照更新**。切分输入、用全文解析校验最终语法树均在计时之外完成。

| 输入 | 追加次数 | 优化前（261b29f） | 优化后（0b22c2b） | 峰值 RSS 前 → 后 |
| --- | ---: | ---: | ---: | ---: |
| 单段长纯文本 | 3,328 | 630.21 ms | 8.73 ms | 8.48 → 8.20 MiB |
| 含行内标记的短段落 | 2,496 | 6.17 ms | 5.57 ms | 12.78 → 12.62 MiB |
| 后置引用定义 | 921 | 207.14 ms | 1.35 ms | 9.31 → 8.19 MiB |
| 先定义后多次引用 | 401 | 170.41 ms | 0.89 ms | 8.28 → 7.33 MiB |
| 标题、任务和行内公式 | 976 | 3.75 ms | 3.40 ms | 9.89 → 9.70 MiB |

使用同一套 SwiftPM Release 测试程序，在 Apple M4 上分别编译两个版本。每项每版运行三个独立进程，每个进程预热一次、计时五次，表中取三轮中位数的中位数。峰值 RSS 来自 macOS 的 `/usr/bin/time -l`，包含运行时、输入、分片、对照语法树和快照，小幅差异可能来自分配器波动。

旧实现在遇到引用定义后会持续重建全文。后置定义样本 921 次追加累计返回的顶层块数由 576,945 降至 3,441，先定义后多次引用样本由 206,272 降至 1,408。实际收益受文档结构、分片大小和定义位置影响。详见[流式更新指南](../Docs/Guide.zh-CN.md#应用流式更新)。
