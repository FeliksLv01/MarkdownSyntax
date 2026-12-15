# Apply streaming updates

Keep a document snapshot in sync with a sequence of incoming strings.

## Append chunks in order

Each call to ``MarkdownStream/append(_:)`` returns a ``MarkdownStream/Update``. Apply the update before reading the next chunk.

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

`BlockReader` scans UTF-8 lines, collects definitions and identifies a reusable prefix. `InlineParser` resolves inline content after block parsing so forward references can work. ``MarkdownStream`` can discard completed source before the first block that might reference a later definition. It caches definitions only after a safe blank line. A new definition may replay the retained suffix, including blocks with unrelated links.

With `.standard` or `[]`, a simple one-line paragraph can continue by scanning only the new text. Adding `.cjkFriendlyEmphasis` preserves this optimization. Whitespace at the end is preserved for later hard breaks. A new marker or line ending can force the current paragraph to be parsed again. Snapshots still contain the entire changed block, so appending to a shared String may copy it. This API does not guarantee constant time per chunk.

See the [stream benchmark](https://github.com/FeliksLv01/MarkdownSyntax/blob/main/Benchmarks/README.md#streaming) for replay time, returned block counts and process memory.
