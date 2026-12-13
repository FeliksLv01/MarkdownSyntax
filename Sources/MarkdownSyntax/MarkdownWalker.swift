/// Depth-first traversal in source order. Override either visit method to collect
/// values. Call descend(into:) from the override to continue into that subtree.
public protocol MarkdownWalker {
    /// Visits a block. Call `descend(into:)` to continue into its children.
    mutating func visit(_ block: MarkdownBlock)
    /// Visits an inline node. Return without descending to skip nested content.
    mutating func visit(_ inline: MarkdownInline)
}

extension MarkdownWalker {
    /// Visits each top-level block in document order.
    public mutating func walk(_ document: MarkdownDocument) {
        for block in document.blocks { visit(block) }
    }

    /// Continues into the child blocks and inline content by default.
    public mutating func visit(_ block: MarkdownBlock) { descend(into: block) }

    /// Continues into the inline children by default.
    public mutating func visit(_ inline: MarkdownInline) { descend(into: inline) }

    /// Visits the contents of a block, including list items and table cells.
    public mutating func descend(into block: MarkdownBlock) {
        switch block {
        case .paragraph(let content), .heading(_, let content):
            for inline in content { visit(inline) }
        case .footnoteDefinition(_, let children), .quote(let children):
            for child in children { visit(child) }
        case .list(_, let items):
            for item in items {
                for child in item.blocks { visit(child) }
            }
        case .table(let table):
            visitRow(table.header)
            for row in table.rows { visitRow(row) }
        case .html, .code, .math, .thematicBreak:
            break
        }
    }

    /// Visits nested inline nodes, including link labels and image descriptions.
    public mutating func descend(into inline: MarkdownInline) {
        switch inline {
        case .emphasis(let content), .strong(let content), .strikethrough(let content),
            .attributes(_, let content), .link(_, let content), .image(_, let content):
            for child in content { visit(child) }
        case .footnoteReference, .html, .text, .code, .symbol, .math, .softBreak, .hardBreak:
            break
        }
    }

    private mutating func visitRow(_ row: MarkdownTable.Row) {
        for cell in row {
            for inline in cell { visit(inline) }
        }
    }
}
