# ``MarkdownSyntax``

Parse Markdown into a typed Swift syntax tree and update it as text arrives.

## Overview

Use ``MarkdownDocument`` for a complete string, or ``MarkdownStream`` for append-only input. Both produce blocks and inline nodes that you can inspect, transform or render in your own app. The package uses Swift 6 and Foundation with no external dependencies.

Start with <doc:GettingStarted> or read the <doc:ChineseGuide> in Chinese.

```swift
import MarkdownSyntax

let source = "## Notes\n\n- [x] Read **Markdown**"
let document = MarkdownDocument(parsing: source)
if case let .list(_, items) = document.blocks.last {
    print(items.first?.checked == true)
}
```

The default dialect includes tables, task lists, strikethrough, smart punctuation, symbol links and LaTeX math. Use ``MarkdownOptions`` to choose a different set of extensions.

## Topics

### Getting started

- <doc:GettingStarted>
- <doc:Parsing>
- <doc:Walking>
- <doc:Streaming>
- <doc:ChineseGuide>

### Parsing and streaming

- ``MarkdownDocument``
- ``MarkdownOptions``
- ``MarkdownStream``
- ``MarkdownStream/Update``

### Working with the tree

- ``MarkdownWalker``
- ``MarkdownBlock``
- ``MarkdownInline``
- ``MarkdownListItem``
- ``MarkdownTable``
- ``MarkdownDestination``
