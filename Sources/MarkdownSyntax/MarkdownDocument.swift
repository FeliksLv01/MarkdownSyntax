/// A standalone Markdown syntax tree. Parse a string or construct a tree directly.
public struct MarkdownDocument: Sendable, Equatable {
    public var blocks: [MarkdownBlock]

    public init(blocks: [MarkdownBlock] = []) {
        self.blocks = blocks
    }

    public init(parsing source: String, options: MarkdownOptions = .standard) {
        self.blocks = BlockReader.read(Array(source.utf8)[...], options: options).blocks
    }
}

/// Append-only session. Keep one instance per document. Apply updates in order.
public struct MarkdownStream: Sendable {
    public struct Update: Sendable {
        /// Replace the previous snapshot from this top-level block index to the end.
        public let replaceFrom: Int
        public let blocks: [MarkdownBlock]

        public func apply(to document: inout MarkdownDocument) {
            document.blocks.replaceSubrange(replaceFrom..., with: blocks)
        }
    }

    // Keep source bytes because a later reference definition may affect any earlier block.
    private var source = [UInt8]()
    private var offset = 0
    private var committed = 0

    private let options: MarkdownOptions
    public init(options: MarkdownOptions = .standard) { self.options = options }

    public mutating func append(_ delta: String) -> Update {
        source.append(contentsOf: delta.utf8)
        var result = BlockReader.read(source[offset...], options: options)
        if result.hasDefinitions && offset > 0 {
            committed = 0
            offset = 0
            result = BlockReader.read(source[...], options: options)
        }
        let update = Update(replaceFrom: committed, blocks: result.blocks)
        if !result.hasDefinitions, let boundary = result.boundary {
            committed += boundary.count
            offset = boundary.offset
        }
        return update
    }
}
