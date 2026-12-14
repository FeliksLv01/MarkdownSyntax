# MarkdownSyntax

[![Swift CI](https://github.com/FeliksLv01/MarkdownSyntax/actions/workflows/test.yml/badge.svg?branch=main)](https://github.com/FeliksLv01/MarkdownSyntax/actions/workflows/test.yml)

English · [简体中文](README.zh-CN.md)   |   [DocC](https://felikslv01.github.io/MarkdownSyntax/documentation/markdownsyntax/) · [Guide](Docs/Guide.md) · [Example](Examples/Sources/Inspect/main.swift) · [Benchmark](Benchmarks/README.md) · [Compatibility](Compatibility/README.md)

MarkdownSyntax is a pure Swift Markdown parser. Parse a complete document or append text as it arrives. Both paths produce the same typed syntax tree.

- **Swift 6.0+**, zero external or framework dependencies (Swift Standard Library only). No third-party packages, Foundation, C targets or UI frameworks.
- **Syntax extensions** for tables, task lists, strikethrough, and LaTeX math (inline or display).
- **Streaming updates** return the changed suffix of top-level blocks so your app can reuse the stable prefix.

## Try it

The [Inspect example](Examples/Sources/Inspect/main.swift) streams five chunks and checks the result against a full parse. Pass a UTF-8 file path to inspect your own document.

```sh
git clone https://github.com/FeliksLv01/MarkdownSyntax.git
cd MarkdownSyntax
swift run --package-path Examples Inspect
swift run --package-path Examples Inspect README.md
```

## Install with Swift Package Manager

In Xcode, choose **File → Add Package Dependencies**, enter the repository URL below, select version `0.2.0` or later in the 0.2 series and add the `MarkdownSyntax` product. In `Package.swift`, add these entries to the package and target dependency lists.

```swift
// Package.dependencies
.package(url: "https://github.com/FeliksLv01/MarkdownSyntax.git", .upToNextMinor(from: "0.2.0"))

// Target.dependencies
.product(name: "MarkdownSyntax", package: "MarkdownSyntax")
```

For local development, see the [example manifest](Examples/Package.swift) for a path dependency.

SwiftPM checks out the repository and links only the `MarkdownSyntax` library. The separate `Benchmarks` and `Compatibility` packages stay out of your app. To export just the library manifest and Swift sources, run `Scripts/archive.sh` from the repository root. It writes `.build/MarkdownSyntax.zip`.

## Read a syntax tree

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

This prints `H1` and `F = ma`. The paragraph contains an inline `.math` node. Use a [walker](Docs/Guide.md) to find formulas and links inside nested content. The library leaves rendering to your application.

## Stream Markdown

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

The last chunk resolves the link in the second block. The heading stays intact. Apply each update in order to the same snapshot. See the [streaming guide](Docs/Guide.md#apply-streaming-updates).

## Performance

Parsing a **1 MiB mixed document** took **15.97 ms** on iPhone 12 and **9.20 ms** on Mac M4. MarkdownSyntax achieved **11.74×** and **10.48×** the throughput of swift-markdown 0.9.0, respectively. The document mixes English and Chinese prose, nested lists, tables, tasks, links and code.

Both devices used single-threaded Release builds. Each time is the median of 30 runs after four warm-ups, including tree construction and disposal, excluding layout and rendering. The trees carry different metadata. The baseline has no equivalent math nodes. See [methodology and reproduction steps](Benchmarks/README.md).

### iPhone 12 · A14 · iOS 27.2.1

| Input | MarkdownSyntax | swift-markdown 0.9.0 | Throughput ratio |
| --- | ---: | ---: | ---: |
| 64 KiB mixed | 1.01 ms | 11.52 ms | 11.36× |
| 256 KiB mixed | 3.96 ms | 46.18 ms | 11.66× |
| 1 MiB mixed | 15.97 ms | 187.44 ms | 11.74× |
| 4 MiB mixed | 64.37 ms | 752.27 ms | 11.69× |
| CommonMark spec text | 1.69 ms | 10.19 ms | 6.03× |
| 1 MiB plain paragraph | 1.19 ms | 2.65 ms | 2.23× |
| 1 MiB with trailing bold text | 1.20 ms | 2.66 ms | 2.23× |
| 1 MiB with a trailing link | 1.20 ms | 2.71 ms | 2.25× |
| 1 MiB with trailing inline code | 1.20 ms | 2.65 ms | 2.22× |
| 256 KiB dense inline markup | 9.33 ms | 70.13 ms | 7.52× |
| 256 KiB LaTeX | 2.61 ms | — | — |

### Mac · Apple M4 · macOS 27.2.1

| Input | MarkdownSyntax | swift-markdown 0.9.0 | Throughput ratio |
| --- | ---: | ---: | ---: |
| 64 KiB mixed | 0.57 ms | 5.84 ms | 10.25× |
| 256 KiB mixed | 2.29 ms | 23.55 ms | 10.29× |
| 1 MiB mixed | 9.20 ms | 96.43 ms | 10.48× |
| 4 MiB mixed | 36.81 ms | 386.66 ms | 10.50× |
| CommonMark spec text | 1.03 ms | 5.42 ms | 5.28× |
| 1 MiB plain paragraph | 0.78 ms | 1.49 ms | 1.92× |
| 1 MiB with trailing bold text | 0.76 ms | 1.47 ms | 1.92× |
| 1 MiB with a trailing link | 0.74 ms | 1.43 ms | 1.93× |
| 1 MiB with trailing inline code | 0.79 ms | 1.49 ms | 1.89× |
| 256 KiB dense inline markup | 5.27 ms | 35.99 ms | 6.83× |
| 256 KiB LaTeX | 1.50 ms | — | — |

### Focused and streaming benchmarks on Mac

[Focused benchmarks](Benchmarks/README.md#focused-parser-benchmarks) cover automatic links, inline HTML, multiline paragraphs and unmatched emphasis delimiters.

[Streaming benchmarks](Benchmarks/README.md#streaming) measure total replay time with 64 characters per chunk. Applying 3,328 updates to one long plain paragraph took 9.48 ms. A mixed document with headings, tasks and math took 2.17 ms for 976 updates.

## Status and testing

The API is experimental. Native tests have run on macOS, Linux and the iOS Simulator. iOS, Mac Catalyst, tvOS, watchOS and visionOS builds have been checked. CI runs on macOS and Linux.

The [compatibility suite](Compatibility/README.md) covers 670 CommonMark examples and runs 300 upstream Swift tests through an adapter. The public API has its own node types and omits source ranges and formatters.

```sh
swift test
swift test -c release
```

When reporting a parsing issue, include the smallest input, options, expected tree and actual tree. For performance changes, include the machine, toolchain and benchmark results.
