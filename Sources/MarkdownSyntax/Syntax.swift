/// A block in a Markdown document.
public enum MarkdownBlock: Sendable, Equatable {
    case paragraph([MarkdownInline])
    case heading(level: Int, content: [MarkdownInline])
    case quote([MarkdownBlock])
    /// Ordered lists carry the first ordinal. Unordered lists use nil.
    case list(start: Int?, items: [MarkdownListItem])
    /// An unfinished fenced block has isClosed set to false.
    case code(language: String, source: String, isClosed: Bool)
    case math(String)
    case thematicBreak
    case table(MarkdownTable)
}

public struct MarkdownListItem: Sendable, Equatable {
    /// nil for an ordinary list item.
    public let checked: Bool?
    public let blocks: [MarkdownBlock]

    public init(checked: Bool? = nil, blocks: [MarkdownBlock]) {
        self.checked = checked
        self.blocks = blocks
    }
}

public struct MarkdownTable: Sendable, Equatable {
    public typealias Row = [[MarkdownInline]]
    public enum Alignment: Sendable, Equatable { case unspecified, left, right, center }
    public let alignments: [Alignment]
    public let header: Row
    public let rows: [Row]

    public init(alignments: [Alignment], header: Row, rows: [Row]) {
        self.alignments = alignments
        self.header = header
        self.rows = rows
    }
}

public struct MarkdownDestination: Sendable, Equatable {
    public let url: String
    public let title: String?

    public init(url: String, title: String? = nil) {
        self.url = url
        self.title = title
    }
}

public enum MarkdownInline: Sendable, Equatable {
    case text(String)
    case code(String)
    case symbol(String)
    case math(String)
    case emphasis([MarkdownInline])
    case strong([MarkdownInline])
    case strikethrough([MarkdownInline])
    case link(MarkdownDestination, label: [MarkdownInline])
    case image(MarkdownDestination, alt: [MarkdownInline])
    case softBreak
    case hardBreak
}
