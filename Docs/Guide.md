# Working with MarkdownSyntax

[Overview](../README.md) · [简体中文](Guide.zh-CN.md) · [Inspect](../Examples/Sources/Inspect/main.swift)

## Choose a dialect

An explicit option set replaces the defaults. Start from `.standard` when enabling one extra feature. Use `[]` for the CommonMark baseline.

```swift
import MarkdownSyntax

let source = "~~old~~"
let plain = MarkdownDocument(parsing: source, options: [])
let extended = MarkdownDocument(parsing: source, options: [.standard, .footnotes])
assert(plain.blocks == [.paragraph([.text("~~old~~")])])
assert(extended.blocks == [.paragraph([.strikethrough([.text("old")])])])
```

| Option | Behavior |
| --- | --- |
| `.standard` | Combines the next six options. |
| `.smart` | Typographic quotes, dashes and ellipses. |
| `.tables` | Pipe tables with column alignment. |
| `.tasks` | Checkbox state on list items. |
| `.strikethrough` | Double tildes. Add `.singleTilde` for single tildes. |
| `.symbols` | Symbol links delimited by double backticks. |
| `.math` | Inline and display LaTeX. |
| `.cjkFriendlyEmphasis` | Use CJK punctuation rules for emphasis, strong emphasis and enabled strikethrough. |
| `.autolinks` | Detect bare links in prose. |
| `.footnotes` | Footnote references and definitions. |
| `.attributes` | Custom attributes such as `^[text](color: red)`. |
| `.inlineOnly` | Parse a single paragraph without block syntax. |
| `.preserveWhitespace` | Parse inline syntax and retain whitespace in text nodes. |
| `.extendedNesting` | Raises depth limits. Reserve this for a dedicated large-stack thread with trusted input. |

Pass `[.standard, .cjkFriendlyEmphasis]` to enable the [CJK-friendly extension](https://github.com/tats-u/markdown-cjk-friendly/blob/d79439994e465ab32b8d476b02afd6f6501e4711/specification.md). In `前**（标题）**后`, the parenthesized title becomes strong emphasis. It can also contain inline code. Intraword underscores keep their usual restrictions.

## Read nodes

`MarkdownDocument.blocks` is an ordered array of [value types](../Sources/MarkdownSyntax/Syntax.swift). Paragraphs and headings hold inline arrays. Quotes contain blocks. A list item owns blocks and an optional `checked` value. Ordinary items have `nil`, unchecked tasks have `false`. A table row is an array of cells, each containing inline nodes.

Use Swift raw strings for LaTeX. Inline math uses `\(...\)`. Place `$$...$$` or `\[...\]` in a standalone block. Nodes store the formula body. Single dollar signs stay literal. Code spans and fences keep their contents as code.

```swift
import MarkdownSyntax

let math = MarkdownDocument(parsing: #"""
\(x^2\)

\[y^2\]
"""#)
assert(math.blocks == [.paragraph([.math("x^2")]), .math("y^2")])
```

## Collect nested links

A walker visits nodes in source order. When overriding `visit`, call `descend(into:)` to continue into the children. Return early to skip a subtree, for example an image's alt text.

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

Validate URL schemes before opening links and sanitize raw HTML before rendering untrusted documents.

## Apply streaming updates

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

The output is `0 1`, `1 1`, then `1 1`. The last chunk resolves the link in the second block. The heading stays intact. Replace the suffix starting at `replaceFrom` with all of `change.blocks`. The index counts top-level blocks from zero. A UI can retain views before that index.

Keep one stream per document and apply each update once, in order, to its matching snapshot. A fenced code block can arrive with `isClosed == false` and change later. For edits to earlier text, start a new stream or parse the whole string.

## Parsing costs

[BlockReader](../Sources/MarkdownSyntax/BlockReader.swift) scans UTF-8 lines, collects definitions and identifies a reusable prefix. [InlineParser](../Sources/MarkdownSyntax/Inline.swift) resolves inline content after block parsing so forward references can work. [MarkdownStream](../Sources/MarkdownSyntax/MarkdownDocument.swift) can discard completed source before the first block that might reference a later definition. It caches definitions only after a safe blank line. A new definition may replay the retained suffix, including blocks with unrelated links.

With `.standard` or `[]`, a simple one-line paragraph can continue by scanning only the new text. Adding `.cjkFriendlyEmphasis` preserves this optimization. Whitespace at the end is preserved for later hard breaks. A new marker or line ending can force the current paragraph to be parsed again. Snapshots still contain the entire changed block, so appending to a shared String may copy it. This API does not guarantee constant time per chunk.

See the [stream benchmark](../Benchmarks/README.md#streaming) for replay time, returned block counts and process memory.
