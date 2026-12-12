# MarkdownSyntax

A standalone Markdown parser written in Swift. It produces a typed syntax tree for analysis, rendering and incremental consumers. The package uses Foundation and has no external dependencies.

The API and Markdown dialect are experimental. The package requires Swift tools 6.0 or later.

## Local installation

With the library next to your package, add `.package(path: "../MarkdownSyntax")` to your package dependencies and `.product(name: "MarkdownSyntax", package: "MarkdownSyntax")` to a target.

## Parse a document

```swift
import MarkdownSyntax

let document = MarkdownDocument(parsing: #"""
# Example

Energy \(E = mc^2\).

$$
\frac{1}{2}
$$
"""#)

for block in document.blocks {
    if case let .heading(level, content) = block {
        print(level, content)
    }
}
```

`MarkdownBlock` and `MarkdownInline` are value types with associated values. A list item owns its child blocks. Paragraphs, headings and table cells own inline content. A code block carries its language, source and closing state. Inline and display math store LaTeX without the delimiters. A single dollar sign stays literal.

## Walk a tree

```swift
struct Links: MarkdownWalker {
    var urls: [String] = []

    mutating func visit(_ inline: MarkdownInline) {
        if case let .link(target, _) = inline { urls.append(target.url) }
        descend(into: inline)
    }
}

var links = Links()
links.walk(MarkdownDocument(parsing: "[Example](https://example.org)"))
print(links.urls)
```

The walker visits children in source order. Skip `descend(into:)` to skip a subtree.

## Append text

```swift
var stream = MarkdownStream()
var snapshot = MarkdownDocument()
for delta in ["# Title\n\n", "[label][id]\n\n", "[id]: https://example.org"] {
    let change = stream.append(delta)
    change.apply(to: &snapshot)
}
```

Use one stream per document and apply updates in order to its matching snapshot. Each update replaces the suffix starting at `replaceFrom` with `blocks`. An adapter can map only those new blocks. An earlier block can change when a reference definition arrives. For arbitrary edits, start a new stream or parse the complete string.

## Implementation and limits

1. `BlockReader` scans UTF-8 lines into a temporary outline, records reference definitions and identifies a reusable prefix. Fences, lists and pending display math can keep that prefix open.
2. `InlineParser` resolves inline content against the document's definitions. Temporary byte slices stay inside the parse. The public tree owns its strings.
3. `MarkdownStream` retains the source for invalidation and asks the same block reader to parse the mutable suffix. Documents containing reference definitions fall back to full parsing. Long single paragraphs may also require a full pass per append.

## Dialects

Use `MarkdownDocument(parsing: source, options: [])` for the CommonMark baseline.
The default `.standard` enables smart punctuation, tables, task items, double-tilde strikethrough, symbol links and math. Math uses `\(...\)` inline and standalone `$$...$$` or `\[...\]` blocks. Other options include autolinks, single-tilde strikethrough, footnotes, custom attributes, inline-only parsing and whitespace preservation.

Ordinary parses limit nested containers and inline recursion. Use `.extendedNesting` only on a dedicated thread with enough stack for traversal and destruction. The public tree has no source ranges or renderer. Treat HTML and link destinations as untrusted data.

## Platforms and tests

The SwiftPM library imports only Foundation beyond the Swift standard library. It has no declared platform restriction, UI framework, C target, binary target or external package dependency. The toolchain must provide Foundation including regular expressions.

Run `swift test` and `swift test -c release`. CI targets macOS, Linux and Windows. The optional [compatibility tests](Compatibility/README.md) have their own manifest and are isolated from the library.

## Performance

See the [Release benchmark](Benchmarks/README.md) for reproducible full-document measurements against swift-markdown.
