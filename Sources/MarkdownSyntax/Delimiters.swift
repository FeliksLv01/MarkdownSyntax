/// Resolve delimiter runs after opaque inline tokens have been recognized.
/// An opener retains its original length for CommonMark's multiple-of-three rule.
struct Delimiters {
    struct Run {
        let byte: UInt8
        let length: Int
        let index: Int
        let canClose: Bool
        var remaining: Int
        let sourceEnd: Int
    }

    var stack = [Run]()
    // A repeated closer cannot match a prefix that already failed under
    // the same flanking and length rules. Clear the hint whenever we pop.
    private var miss: (byte: UInt8, opens: Bool, width: Int, count: Int)?

    // Track open quote positions on stacks so nested quotes keep outer matches.
    private var singleQuoteStack = [Int]()
    private var doubleQuoteStack = [Int]()
    var nodes = [MarkdownInline]()

    /// Most paragraphs already alternate text and markup. Pass the array
    /// through unchanged unless literal delimiters left adjacent text nodes.
    func resolved() -> [MarkdownInline] {
        guard nodes.count > 1 else { return nodes }
        var previousWasText = false
        for node in nodes {
            if case .text = node {
                if previousWasText { return Self.joined(nodes[...]) }
                previousWasText = true
            } else {
                previousWasText = false
            }
        }
        return nodes
    }

    static func joined(_ slice: ArraySlice<MarkdownInline>) -> [MarkdownInline] {
        if slice.count <= 1 { return Array(slice) }
        var hasAdjacentText = false
        var prevText = false
        for node in slice {
            if case .text = node {
                if prevText {
                    hasAdjacentText = true
                    break
                }
                prevText = true
            } else {
                prevText = false
            }
        }
        if !hasAdjacentText { return Array(slice) }
        var result = [MarkdownInline]()
        result.reserveCapacity(slice.count)
        var text = ""
        for node in slice {
            if case .text(let s) = node {
                text += s
            } else {
                if !text.isEmpty {
                    result.append(.text(text))
                    text = ""
                }
                result.append(node)
            }
        }
        if !text.isEmpty { result.append(.text(text)) }
        return result
    }

    @inline(__always)
    private static func rawDelimiter(_ b: UInt8, count: Int) -> MarkdownInline {
        switch (b, count) {
        case (ASCII.star, 1): return .text("*")
        case (ASCII.star, 2): return .text("**")
        case (ASCII.underscore, 1): return .text("_")
        case (ASCII.underscore, 2): return .text("__")
        case (ASCII.tilde, 1): return .text("~")
        case (ASCII.tilde, 2): return .text("~~")
        default: return .text(String(repeating: String(UnicodeScalar(b)), count: count))
        }
    }

    mutating func process(
        _ input: Bytes,
        at i: Int,
        width: Int,
        options: MarkdownOptions,
        recorder: UnsafeMutablePointer<SourceSpanRecorder>? = nil
    ) {
        let b = input[i]
        let before: UInt8 = i == input.startIndex ? ASCII.space : input[i - 1]
        let after: UInt8 = i + width == input.endIndex ? ASCII.space : input[i + width]
        func flags(_ byte: UInt8, previous: Bool) -> (Bool, Bool) {
            if byte < 128 { return (byte <= ASCII.space, byte.asciiPunctuation) }
            let scalar =
                previous
                ? input[..<i].suffix(4).string.unicodeScalars.last
                : input[(i + width)...].prefix(4).string.unicodeScalars.first
            guard let s = scalar else { return (false, false) }
            switch s.properties.generalCategory {
            case .connectorPunctuation, .dashPunctuation, .closePunctuation,
                .finalPunctuation, .initialPunctuation, .otherPunctuation,
                .openPunctuation, .currencySymbol, .modifierSymbol,
                .mathSymbol, .otherSymbol:
                return (false, true)
            default:
                return (s.properties.isWhitespace, false)
            }
        }
        let (ws1, p1) = flags(before, previous: true)
        let (ws2, p2) = flags(after, previous: false)
        let left = !ws2 && (!p2 || ws1 || p1)
        let right = !ws1 && (!p1 || ws2 || p2)
        if b == ASCII.apos || b == ASCII.quote {
            let canOpen = left && !right && before != ASCII.rbracket && before != ASCII.rparen
            let isSingle = b == ASCII.apos
            if right {
                let pos = isSingle ? singleQuoteStack.popLast() : doubleQuoteStack.popLast()
                if let pos, pos < nodes.count {
                    nodes[pos] = .text(isSingle ? "‘" : "“")
                }
            } else if canOpen {
                if isSingle { singleQuoteStack.append(nodes.count) } else { doubleQuoteStack.append(nodes.count) }
            }
            nodes.append(.text(isSingle ? "’" : canOpen ? "“" : "”"))
            return
        }
        let opens = left && (b != ASCII.underscore || !right || p1)
        let closes = right && (b != ASCII.underscore || !left || p2)
        if b == ASCII.tilde && (width > 2 || (width == 1 && !options.contains(.singleTilde))) {
            nodes.append(Self.rawDelimiter(b, count: width))
            return
        }
        // A single run can otherwise form an arbitrarily deep tree on destruction.
        if width > 512 && !options.contains(.extendedNesting) {
            nodes.append(Self.rawDelimiter(b, count: width))
            return
        }
        var remaining = width
        while closes && remaining > 0 && !stack.isEmpty {
            let lower: Int
            if let miss, miss.byte == b, miss.opens == opens, miss.width == width {
                lower = miss.count
            } else {
                lower = 0
            }
            guard
                let match = stack[lower...].lastIndex(where: { opener in
                    if opener.byte != b { return false }
                    if b == ASCII.tilde { return opener.length == width }
                    return !((opens || opener.canClose) && (opener.length + width) % 3 == 0 && (opener.length % 3 != 0 || width % 3 != 0))
                })
            else {
                miss = (b, opens, width, stack.count)
                break
            }
            miss = nil
            var opener = stack[match]
            let used = min(opener.remaining, remaining, 2)
            let content = Self.joined(nodes[(opener.index + 1)...])
            nodes.removeSubrange(opener.index...)
            stack.removeSubrange(match...)
            while let last = singleQuoteStack.last, last >= opener.index { singleQuoteStack.removeLast() }
            while let last = doubleQuoteStack.last, last >= opener.index { doubleQuoteStack.removeLast() }
            let consumedBefore = width - remaining
            opener.remaining -= used
            remaining -= used
            if let recorder {
                // Span covers the matched opener delimiter bytes through the matched closer delimiter bytes.
                let spanStart = opener.sourceEnd - opener.length + opener.remaining
                let spanEnd = i + consumedBefore + used
                let kind: MarkdownSpan.Kind = b == ASCII.tilde ? .strikethrough : (used == 2 ? .strong : .emphasis)
                recorder.pointee.recordInline(kind, start: spanStart, end: spanEnd)
            }
            if opener.remaining > 0 {
                stack.append(opener)
                nodes.append(Self.rawDelimiter(b, count: opener.remaining))
            }
            nodes.append(b == ASCII.tilde ? .strikethrough(content) : used == 2 ? .strong(content) : .emphasis(content))
        }
        if remaining > 0 {
            if opens && (options.contains(.extendedNesting) || stack.count < 256) {
                stack.append(Run(byte: b, length: width, index: nodes.count, canClose: closes, remaining: remaining, sourceEnd: i + width))
            }
            nodes.append(Self.rawDelimiter(b, count: remaining))
        }
    }
}
