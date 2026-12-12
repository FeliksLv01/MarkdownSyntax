# Full-document parsing benchmark

[Overview](../README.md) · [简体中文](README.zh-CN.md)

Run from the repository root on macOS 13+ with Swift 6.2+, Python 3, Git and tar.

```sh
Benchmarks/run.sh > /tmp/markdown.csv
```

This standalone Release executable compares the public document constructors. The baseline uses the original swift-markdown 0.9.0 and swift-cmark 0.9.0 sources with the upstream local-dependencies flag. The script exports pinned tags from sibling checkouts or downloads missing repositories. Its build directory is independent of the compatibility bridge. The library gains no dependencies.

- Each parser receives the same in-memory Swift String. The timer covers a fresh parse, top-level child count and disposal of the document. Input generation, file I/O, rendering and incremental updates are excluded.
- Each case uses four untimed calls per engine, then 30 timed calls per engine with rotating order on one thread. Median is the mean of the two central durations. P95 uses the nearest rank. Throughput uses the median and UTF-8 byte length.
- Both parsers use their default options. A third run sets swift-markdown's disableSourcePosOpts flag. Each API builds its own tree with different metadata and feature support. Top-level counts are a sanity check, not a semantic comparison. These timings do not isolate the underlying C parser.
- Mixed inputs repeat whole bilingual sections with headings, quotes, tasks, nested lists, tables, fenced code and inline markup. Sizes are rounded down to whole sections. The spec case parses the full upstream test/spec.txt as a single document. The plain paragraph repeats bilingual text to about 1 MiB. The late-strong, late-link and late-code cases append one formatted span to that same paragraph to detect rescanning of the plain prefix. The inline-heavy case repeats short formatted paragraphs. Math runs only on MarkdownSyntax because the baseline lacks matching math nodes.

## Baseline

[Apple M4 results](macos-m4.csv) were collected on macOS 27.2.1 arm64 with Apple Swift 6.4.2, using MarkdownSyntax revision 90b0d68. Use the same machine and power settings for regression comparisons.
