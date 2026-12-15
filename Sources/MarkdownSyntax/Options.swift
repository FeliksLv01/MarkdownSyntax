/// Extensions layered on the CommonMark grammar.
public struct MarkdownOptions: OptionSet, Sendable {
    /// The bit mask of enabled extensions.
    public let rawValue: Int
    /// Creates an option set from its bit mask.
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// Converts straight quotes, dash sequences and ellipses to typographic punctuation.
    public static let smart = Self(rawValue: 1)
    /// Recognizes pipe tables and column alignment markers.
    public static let tables = Self(rawValue: 2)
    /// Recognizes text between pairs of double tildes.
    public static let strikethrough = Self(rawValue: 4)
    /// Parses list item checkboxes into ``MarkdownListItem/checked``.
    public static let tasks = Self(rawValue: 8)
    /// Interprets double-backtick code spans as symbol references.
    public static let symbols = Self(rawValue: 16)
    /// Recognizes inline and display LaTeX delimiters. A single dollar sign stays literal.
    public static let math = Self(rawValue: 32)
    /// Allows a single tilde as a delimiter when ``strikethrough`` is enabled.
    public static let singleTilde = Self(rawValue: 64)
    /// Detects bare URLs and email addresses in prose.
    public static let autolinks = Self(rawValue: 128)
    /// Parses attributed text and named attribute definitions.
    public static let attributes = Self(rawValue: 256)
    /// Recognizes footnote definitions and references.
    public static let footnotes = Self(rawValue: 512)
    /// Permit exceptionally deep trees for consumers using a dedicated large stack.
    /// Keep disabled for ordinary app threads.
    public static let extendedNesting = Self(rawValue: 1024)
    /// Parse one paragraph without block syntax.
    public static let inlineOnly = Self(rawValue: 2048)
    /// Parse inline syntax and keep whitespace, including line breaks, in text nodes.
    public static let preserveWhitespace = Self(rawValue: 4096)
    /// Record UTF-8 source byte ranges for blocks and inline constructs in ``MarkdownDocument/sourceMap``.
    public static let sourceRanges = Self(rawValue: 8192)
    /// Applies CJK-friendly punctuation rules to emphasis, strong emphasis and enabled strikethrough.
    public static let cjkFriendlyEmphasis = Self(rawValue: 16384)
    /// Enables smart punctuation, tables, strikethrough, tasks, symbol references and math.
    public static let standard: Self = [.smart, .tables, .strikethrough, .tasks, .symbols, .math]
}
