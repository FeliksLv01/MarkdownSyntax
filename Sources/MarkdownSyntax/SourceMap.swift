/// A syntax span recorded in UTF-8 byte offsets relative to the original input string.
public struct MarkdownSpan: Sendable, Equatable {
    /// The syntactic construct covered by this span.
    public enum Kind: Sendable, Equatable {
        // Block-level constructs
        case paragraph
        case heading(level: Int)
        case quote
        case list
        case codeBlock
        case htmlBlock
        case mathBlock
        case footnoteDefinition
        case thematicBreak
        case table

        // Inline constructs
        case emphasis
        case strong
        case strikethrough
        case codeSpan
        case symbol
        case link
        case image
        case inlineMath
        case inlineHTML
        case footnoteReference
        case attributes
    }

    /// The kind of block or inline construct.
    public let kind: Kind
    /// UTF-8 byte range in the original source string.
    public let utf8Range: Range<Int>

    /// Creates a span with the given syntax kind and UTF-8 byte range.
    public init(kind: Kind, utf8Range: Range<Int>) {
        self.kind = kind
        self.utf8Range = utf8Range
    }
}

/// Source byte-offset metadata produced when ``MarkdownOptions/sourceRanges`` is enabled.
///
/// Use ``blockRanges`` for 1:1 mapping with ``MarkdownDocument/blocks`` (e.g. split-pane sync scrolling
/// or dirty-block updates) and ``spans`` for syntax highlighting or cursor hit-testing in an editor.
public struct MarkdownSourceMap: Sendable, Equatable {
    /// UTF-8 byte ranges for each top-level block in ``MarkdownDocument/blocks``, in matching order.
    public var blockRanges: [Range<Int>]
    /// Block and inline syntax spans in source order.
    public var spans: [MarkdownSpan]

    /// Creates a source map from block ranges and syntax spans.
    public init(blockRanges: [Range<Int>] = [], spans: [MarkdownSpan] = []) {
        self.blockRanges = blockRanges
        self.spans = spans
    }

    /// Converts a UTF-8 byte range from this source map into a `Range<String.Index>` in `source`.
    /// Returns `nil` if the range is out of bounds.
    public static func stringRange(_ utf8Range: Range<Int>, in source: String) -> Range<String.Index>? {
        let utf8 = source.utf8
        guard utf8Range.lowerBound >= 0, utf8Range.upperBound <= utf8.count else { return nil }
        let start = utf8.index(utf8.startIndex, offsetBy: utf8Range.lowerBound)
        let end = utf8.index(start, offsetBy: utf8Range.count)
        return start ..< end
    }

    /// Returns the index of the top-level block containing `utf8Offset`, if any.
    public func blockIndex(atUTF8Offset utf8Offset: Int) -> Int? {
        var low = 0
        var high = blockRanges.count - 1
        while low <= high {
            let mid = (low + high) / 2
            let range = blockRanges[mid]
            if utf8Offset < range.lowerBound {
                high = mid - 1
            } else if utf8Offset >= range.upperBound {
                low = mid + 1
            } else {
                return mid
            }
        }
        return nil
    }
}

/// Internal collector passed by pointer during parsing only when `.sourceRanges` is enabled.
/// Using a value-type struct + `UnsafeMutablePointer` avoids all ARC traffic on the hot path.
struct SourceSpanRecorder {
    var topBlockRanges = [Range<Int>]()
    var spans = [MarkdownSpan]()
    var localMap: [Int]?
    private let offsetMap: [Int]?
    private let baseOffset: Int

    init(offsetMap: [Int]? = nil, baseOffset: Int = 0) {
        self.offsetMap = offsetMap
        self.baseOffset = baseOffset
    }

    @inline(__always)
    func mapRange(_ start: Int, _ end: Int) -> Range<Int> {
        if let map = offsetMap {
            let s = start < map.count ? map[start] : (map.last ?? 0)
            let e = end < map.count ? map[end] : (map.last ?? s)
            return (s + baseOffset) ..< (max(s, e) + baseOffset)
        }
        return (start + baseOffset) ..< (max(start, end) + baseOffset)
    }

    @inline(never)
    mutating func recordBlock(_ kind: MarkdownSpan.Kind, startLine: Bytes, endLine: Bytes, sourceBase: UnsafePointer<UInt8>, isTopLevel: Bool) {
        guard startLine.base == sourceBase && endLine.base == sourceBase else { return }
        let range = mapRange(startLine.startIndex, endLine.endIndex)
        spans.append(MarkdownSpan(kind: kind, utf8Range: range))
        if isTopLevel {
            topBlockRanges.append(range)
        }
    }

    @inline(never)
    mutating func recordInline(_ kind: MarkdownSpan.Kind, start: Int, end: Int) {
        if let local = localMap {
            let s = start < local.count ? local[start] : (local.last ?? 0)
            let e = end < local.count ? local[end] : (local.last ?? s)
            spans.append(MarkdownSpan(kind: kind, utf8Range: mapRange(s, e)))
        } else {
            spans.append(MarkdownSpan(kind: kind, utf8Range: mapRange(start, end)))
        }
    }

    @inline(never)
    mutating func recordNode(_ node: MarkdownInline, start: Int, end: Int) {
        let kind: MarkdownSpan.Kind
        switch node {
        case .code: kind = .codeSpan
        case .symbol: kind = .symbol
        case .link: kind = .link
        case .image: kind = .image
        case .math: kind = .inlineMath
        case .html: kind = .inlineHTML
        case .footnoteReference: kind = .footnoteReference
        case .attributes: kind = .attributes
        default: return
        }
        recordInline(kind, start: start, end: end)
    }

    mutating func finalize() -> MarkdownSourceMap {
        spans.sort { a, b in
            if a.utf8Range.lowerBound != b.utf8Range.lowerBound {
                return a.utf8Range.lowerBound < b.utf8Range.lowerBound
            }
            return a.utf8Range.upperBound > b.utf8Range.upperBound
        }
        return MarkdownSourceMap(blockRanges: topBlockRanges, spans: spans)
    }
}
