# Collect nested links

Use ``MarkdownWalker`` to visit links inside paragraphs, lists and other containers.

## Control traversal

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

## Traverse the whole document

Start with ``MarkdownWalker/walk(_:)``. The default block visitor also visits headings, table cells and nested list items. Override the block visitor if you want to skip whole sections of the tree.
