# Choose syntax extensions

Configure ``MarkdownOptions`` and read block and inline content, including LaTeX formulas.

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

`MarkdownDocument.blocks` is an ordered array of ``MarkdownBlock`` values. Paragraphs and headings hold inline arrays. Quotes contain blocks. A list item owns blocks and an optional `checked` value. Ordinary items have `nil`, unchecked tasks have `false`. A table row is an array of cells, each containing inline nodes.

Use Swift raw strings for LaTeX. Inline math uses `\(...\)`. Place `$$...$$` or `\[...\]` in a standalone block. Nodes store the formula body. Single dollar signs stay literal. Code spans and fences keep their contents as code.

```swift
import MarkdownSyntax

let math = MarkdownDocument(parsing: #"""
\(x^2\)

\[y^2\]
"""#)
assert(math.blocks == [.paragraph([.math("x^2")]), .math("y^2")])
```
