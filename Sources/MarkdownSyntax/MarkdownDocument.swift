/// A standalone Markdown syntax tree. Parse a string or construct a tree directly.
public struct MarkdownDocument: Sendable, Equatable {
    /// The top-level blocks in source order.
    public var blocks: [MarkdownBlock]

    /// Creates a document from existing blocks. Omit the argument for an empty snapshot.
    public init(blocks: [MarkdownBlock] = []) {
        self.blocks = blocks
    }

    /// Parses a complete Markdown string with the selected extensions.
    ///
    /// Pass an empty option set for the CommonMark baseline. An explicit set replaces the defaults.
    public init(parsing source: String, options: MarkdownOptions = .standard) {
        self.blocks = BlockReader.read(Array(source.utf8)[...], options: options).blocks
    }
}

/// Append-only session. Keep one instance per document. Apply updates in order.
public struct MarkdownStream: Sendable {
    /// A replacement for the suffix of the previous document snapshot.
    public struct Update: Sendable {
        /// Replace the previous snapshot from this top-level block index to the end.
        public let replaceFrom: Int
        /// The new top-level blocks starting at ``replaceFrom``. An empty array removes the old suffix.
        public let blocks: [MarkdownBlock]

        /// Applies this update to the matching snapshot.
        ///
        /// Apply each update once, in order. Start with an empty ``MarkdownDocument``.
        public func apply(to document: inout MarkdownDocument) {
            if replaceFrom == 0 {
                document.blocks = blocks
            } else {
                document.blocks.replaceSubrange(replaceFrom..., with: blocks)
            }
        }
    }

    // source[..<offset] is retained only when a future definition might
    // affect an earlier block. committed counts blocks, offset counts bytes.
    private var source = [UInt8]()
    private var offset = 0
    private var committed = 0
    private var replayFrom = 0
    private var definitions = BlockReader.Definitions()
    private var plain = PlainParagraph()

    private let options: MarkdownOptions
    /// Creates an empty session with options that remain fixed across updates.
    public init(options: MarkdownOptions = .standard) { self.options = options }

    /// Appends the next string and returns the blocks that need replacement.
    ///
    /// A later definition can resolve a reference in an earlier block. Always use the returned index.
    /// To change existing text, start a new stream or parse the edited document in full.
    public mutating func append(_ delta: String) -> Update {
        let allowPlain = options == .standard || options.isEmpty
        if offset == source.count && allowPlain {
            if let text = plain.append(delta) {
                return Update(replaceFrom: committed, blocks: [.paragraph([.text(text)])])
            }
            plain.drain(into: &source)
        }
        let previousTailCount = source.count - offset
        source.append(contentsOf: delta.utf8)
        var result = BlockReader.read(source[offset...], options: options, definitions: definitions, trackPrefix: offset == 0)
        if offset > 0 && result.definitions.count != definitions.count {
            // A new definition can change the interpretation of previous links.
            // Rebuild from the first retained chunk, including all definitions.
            committed = replayFrom
            offset = 0
            definitions = .init()
            result = BlockReader.read(source[...], options: options, trackPrefix: true)
        }
        let update = Update(replaceFrom: committed, blocks: result.blocks)
        if let boundary = result.boundary {
            offset = boundary.offset
            if let prefix = result.discardable {
                replayFrom = committed + prefix.count
                offset -= prefix.offset
                // Avoid retaining a large buffer after a large initial chunk.
                if prefix.offset > 4096 {
                    source = Array(source[prefix.offset...])
                } else {
                    source.removeFirst(prefix.offset)
                }
            }
            committed += boundary.count
            definitions = result.definitions
        }
        // A chunk can include the end of one block and the start of another.
        // Promote only a growing paragraph, once, instead of copying every
        // short partial line into and out of the text accumulator.
        let threshold = 256
        if allowPlain, source.count - offset >= threshold,
            previousTailCount < threshold || result.boundary != nil,
            result.blocks.count == (result.boundary?.count ?? 0) + 1,
            case .paragraph = result.blocks.last,
            plain.append(String(decoding: source[offset...], as: UTF8.self)) != nil
        {
            source.removeLast(source.count - offset)
        }
        return update
    }
}
