/// Depth-first traversal in source order. Override either visit method to collect
/// values. Call descend(into:) from the override to continue into that subtree.
public protocol MarkdownWalker {
    mutating func visit(_ block: MarkdownBlock)
    mutating func visit(_ inline: MarkdownInline)
}

extension MarkdownWalker {
    public mutating func walk(_ document: MarkdownDocument) {
        for block in document.blocks { visit(block) }
    }

    public mutating func visit(_ block: MarkdownBlock) { descend(into: block) }

    public mutating func visit(_ inline: MarkdownInline) { descend(into: inline) }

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
