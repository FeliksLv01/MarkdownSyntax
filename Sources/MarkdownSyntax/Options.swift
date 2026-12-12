/// Extensions layered on the CommonMark grammar.
public struct MarkdownOptions: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let smart = Self(rawValue: 1)
    public static let tables = Self(rawValue: 2)
    public static let strikethrough = Self(rawValue: 4)
    public static let tasks = Self(rawValue: 8)
    public static let symbols = Self(rawValue: 16)
    public static let math = Self(rawValue: 32)
    public static let singleTilde = Self(rawValue: 64)
    public static let autolinks = Self(rawValue: 128)
    public static let attributes = Self(rawValue: 256)
    public static let footnotes = Self(rawValue: 512)
    /// Permit exceptionally deep trees for consumers using a dedicated large stack.
    /// Keep disabled for ordinary app threads.
    public static let extendedNesting = Self(rawValue: 1024)
    /// Parse one paragraph without block syntax.
    public static let inlineOnly = Self(rawValue: 2048)
    /// Parse inline syntax and keep whitespace, including line breaks, in text nodes.
    public static let preserveWhitespace = Self(rawValue: 4096)
    public static let standard: Self = [.smart, .tables, .strikethrough, .tasks, .symbols, .math]
}
