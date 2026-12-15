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

The [full-document results](../README.md#performance) were recorded on 2026-12-15. The Mac figures come from the 0.2.0 benchmark on Apple M4 with macOS 27.2.1 and Swift 6.4.2.

We built MarkdownSyntax 0.2.1 with Xcode 27.1 and Swift 6.4 for an iPhone 12 (A14, iOS 27.2). We launched the same Release build five times. For each input and parser, the table reports the median of the five per-launch medians. We divided the aggregate swift-markdown time by the aggregate MarkdownSyntax time before rounding the ratio to two decimal places.

We waited about 80 seconds after the first round and about 20 seconds between subsequent rounds. MarkdownSyntax medians for the 4 MiB mixed document ranged from 66.65 to 74.27 ms. The benchmark did not record Low Power Mode or thermal state.

## Run on iPhone

Install Xcode, XcodeGen and xcbeautify. Configure your development team in Xcode, then connect an unlocked iPhone with Developer Mode enabled (iOS 17+). Replace the sample values with your device identifier, team ID and a unique app bundle identifier.

```sh
xcrun devicectl list devices
export DEVICE_ID="your-device-id"
export DEVELOPMENT_TEAM="your-team-id"
export BUNDLE_ID="com.example.PhoneBench"
Benchmarks/run.sh --ios > /tmp/iphone.csv
```

The script generates an Xcode project, installs the Release app and launches it. Keep the app in the foreground until it shows “Benchmark complete”. The script exports this run locally. Both platforms share the [inputs and timing code](Sources/Benchmark/Benchmark.swift).

## Focused parser benchmarks

Run `Benchmarks/run.sh --focused` to exercise five synthetic inputs of about 128 KiB each. These measure changes within MarkdownSyntax. Only the first two enable `.autolinks` in addition to `.standard`.

| Input | 4bb80b1 | Current | Speedup |
| --- | ---: | ---: | ---: |
| Prose ending in a period, no link | 39.456 ms | 0.456 ms | 86.53× |
| Prose ending in one URL | 39.019 ms | 0.449 ms | 86.90× |
| Repeated inline HTML tags | 36.402 ms | 0.610 ms | 59.68× |
| One paragraph with soft breaks | 1.236 ms | 0.385 ms | 3.21× |
| Unmatched emphasis delimiters | 6.461 ms | 2.736 ms | 2.36× |

Three runs on Apple M4 used the same Release harness for both revisions. Each cell above reports the median of three run medians. To reproduce the old numbers, keep the current benchmark files and use the older library sources. The autolink cases emphasize the cost of rejecting many potential matches. The ratios apply only to the listed inputs.

## Streaming

Run `Benchmarks/run.sh --stream 64` on macOS. The argument is the number of Swift Characters per chunk. Each sample measures the **whole replay**, including applying updates to a snapshot. Splitting the source and checking the final tree against a fresh full parse happen outside the timer.

| Workload | Chunks | Before (261b29f) | Current | Peak RSS before → current |
| --- | ---: | ---: | ---: | ---: |
| Long plain paragraph | 3,328 | 630.21 ms | 9.48 ms | 8.48 → 8.89 MiB |
| Short formatted paragraphs | 2,496 | 6.17 ms | 3.36 ms | 12.78 → 10.91 MiB |
| Late reference definition | 921 | 207.14 ms | 0.92 ms | 9.31 → 7.66 MiB |
| Definition before repeated uses | 401 | 170.41 ms | 0.63 ms | 8.28 → 6.97 MiB |
| Headings, tasks and inline math | 976 | 3.75 ms | 2.17 ms | 9.89 → 8.94 MiB |

These measurements use the same SwiftPM Release harness against each revision on Apple M4. Each workload runs in three independent processes per revision, each with one warm-up and five timed replays. The table reports medians across processes. Peak RSS from macOS `/usr/bin/time -l` includes the runtime, input, chunks, reference tree and snapshots. Small differences can reflect allocator noise.

The reference cases previously rebuilt the document on every subsequent chunk. The late-definition case now returns 3,441 blocks across 921 updates, down from 576,945. The repeated-use case returns 1,408 instead of 206,272. These ratios depend on document structure, chunk size and reference placement. See the [streaming guide](../Docs/Guide.md#apply-streaming-updates) for invalidation and memory limits.
