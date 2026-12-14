/// A block in a Markdown document.
public enum MarkdownBlock: Sendable, Equatable {
    /// A paragraph containing inline content.
    case paragraph([MarkdownInline])
    /// A heading with a level from 1 through 6 and its inline contents.
    case heading(level: Int, content: [MarkdownInline])
    /// A block quotation containing nested blocks.
    case quote([MarkdownBlock])
    /// Ordered lists carry the first ordinal. Unordered lists use nil.
    case list(start: Int?, items: [MarkdownListItem])
    /// A fenced or indented code block. An unfinished fenced block has `isClosed` set to false.
    case code(language: String, source: String, isClosed: Bool)
    /// Raw HTML preserved from the source. Sanitize untrusted HTML before rendering.
    case html(String)
    /// The LaTeX source of a formula without its surrounding delimiters.
    case math(String)
    /// A footnote identifier and the blocks in its definition.
    case footnoteDefinition(String, [MarkdownBlock])
    /// A horizontal separator between sections.
    case thematicBreak
    /// A table with header cells, body rows and column alignments.
    case table(MarkdownTable)
}

/// One item of an ordered, unordered or task list.
public struct MarkdownListItem: Sendable, Equatable {
    /// nil for an ordinary list item.
    public let checked: Bool?
    /// Whether the containing list uses loose paragraph spacing.
    public let loose: Bool
    /// The blocks inside this list item, including any nested lists.
    public let blocks: [MarkdownBlock]

    /// Creates a list item with optional checkbox state and spacing.
    public init(checked: Bool? = nil, loose: Bool = false, blocks: [MarkdownBlock]) {
        self.checked = checked
        self.loose = loose
        self.blocks = blocks
    }
}

/// A pipe table whose cells contain inline syntax.
public struct MarkdownTable: Sendable, Equatable {
    /// An ordered collection of cells, each represented by an array of inline nodes.
    public typealias Row = [[MarkdownInline]]
    /// The horizontal alignment requested for a column.
    public enum Alignment: Sendable, Equatable {
        /// Use the default alignment of the renderer.
        case unspecified
        /// Align content to the left.
        case left
        /// Align content to the right.
        case right
        /// Center content horizontally.
        case center
    }
    /// The requested alignment for each column in source order.
    public let alignments: [Alignment]
    /// The header row, separate from the body rows.
    public let header: Row
    /// The rows below the header.
    public let rows: [Row]

    /// Creates a table from column alignments, a header and body rows.
    public init(alignments: [Alignment], header: Row, rows: [Row]) {
        self.alignments = alignments
        self.header = header
        self.rows = rows
    }
}

/// The destination and optional title of a link or image.
public struct MarkdownDestination: Sendable, Equatable {
    private final class Storage: Sendable, Equatable {
        let url: String
        let title: String?

        init(url: String, title: String?) {
            self.url = url
            self.title = title
        }

        static func == (lhs: Storage, rhs: Storage) -> Bool {
            lhs === rhs || (lhs.url == rhs.url && lhs.title == rhs.title)
        }
    }

    private let storage: Storage

    /// The destination string. Validate the scheme before using it to open a resource.
    public var url: String { storage.url }
    /// The optional title supplied by the author.
    public var title: String? { storage.title }

    /// Creates a destination without checking the URL scheme.
    public init(url: String, title: String? = nil) {
        self.storage = Storage(url: url, title: title)
    }
}

/// A piece of content inside a paragraph, heading, table cell or another inline node.
public enum MarkdownInline: Sendable, Equatable {
    /// Literal text after escape and entity processing.
    case text(String)
    /// A code span with its delimiters removed.
    case code(String)
    /// The identifier of a referenced footnote.
    case footnoteReference(String)
    /// A symbol reference written with double backticks.
    case symbol(String)
    /// Raw HTML preserved from the source. Sanitize untrusted HTML before rendering.
    case html(String)
    /// The LaTeX source of a formula without its surrounding delimiters.
    case math(String)
    /// Emphasized inline content.
    case emphasis([MarkdownInline])
    /// Strongly emphasized inline content.
    case strong([MarkdownInline])
    /// Inline content marked for deletion.
    case strikethrough([MarkdownInline])
    /// A destination and the inline nodes in the link label.
    case link(MarkdownDestination, label: [MarkdownInline])
    /// An image destination and the inline content of its alternative text.
    case image(MarkdownDestination, alt: [MarkdownInline])
    /// An attribute string and the content it describes.
    case attributes(String, [MarkdownInline])
    /// A line ending within a paragraph that the renderer may display as a space.
    case softBreak
    /// An explicit line break inside inline content.
    case hardBreak
}
