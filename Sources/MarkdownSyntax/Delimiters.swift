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

    private static func lastScalar(in bytes: Bytes) -> Unicode.Scalar {
        var parser = Unicode.UTF8.ReverseParser()
        var iterator = bytes.buffer.reversed().makeIterator()
        if case .valid(let encoded) = parser.parseScalar(from: &iterator) { return Unicode.UTF8.decode(encoded) }
        return "\u{FFFD}"
    }

    private static func firstScalar(in bytes: Bytes) -> Unicode.Scalar {
        var parser = Unicode.UTF8.ForwardParser()
        var iterator = bytes.buffer.makeIterator()
        if case .valid(let encoded) = parser.parseScalar(from: &iterator) { return Unicode.UTF8.decode(encoded) }
        return "\u{FFFD}"
    }

    private static func flags(_ scalar: Unicode.Scalar) -> (space: Bool, punctuation: Bool) {
        if scalar.isASCII {
            let byte = UInt8(scalar.value)
            return (byte <= ASCII.space, byte.asciiPunctuation)
        }
        switch scalar.properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .closePunctuation,
            .finalPunctuation, .initialPunctuation, .otherPunctuation,
            .openPunctuation, .currencySymbol, .modifierSymbol,
            .mathSymbol, .otherSymbol:
            return (false, true)
        default:
            return (scalar.properties.isWhitespace, false)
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
        let previous = before < 128 ? Unicode.Scalar(before) : Self.lastScalar(in: input[..<i])
        let next = after < 128 ? Unicode.Scalar(after) : Self.firstScalar(in: input[(i + width)...])
        let quote = b == ASCII.apos || b == ASCII.quote
        let cjk = !quote && (before >= 128 || after >= 128) && options.contains(.cjkFriendlyEmphasis)

        // A text variation selector inherits punctuation from its base. U+FE0F
        // (emoji presentation) and ideographic selectors have separate rules.
        let (ws1, punctuation) = Self.flags(previous)
        var p1 = punctuation
        var base = previous
        if cjk && (0xFE00 ... 0xFE0E).contains(previous.value) {
            // Every selector in U+FE00...U+FE0E occupies three UTF-8 bytes.
            base = Self.lastScalar(in: input[..<(i - 3)])
            p1 = Self.flags(base).punctuation
        }
        let (ws2, p2) = Self.flags(next)
        var left = !ws2 && (!p2 || ws1 || p1)
        var right = !ws1 && (!p1 || ws2 || p2)
        if quote {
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
        // Only a punctuation/non-punctuation boundary can change flanking.
        // Underscores still require whitespace or punctuation on the outside.
        if cjk && b != ASCII.underscore && !ws1 && !ws2 && p1 != p2,
            Self.isCJK(base) || Self.isCJK(next) || (0xE0100 ... 0xE01EF).contains(previous.value)
                || (previous.value == 0xFE01 && Self.isFullwidthQuoteBase(base))
        {
            left = true
            right = true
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

private extension Delimiters {
    // Unicode 18, CommonMark CJK-friendly Amendments.
    // https://github.com/tats-u/markdown-cjk-friendly/blob/d79439994e465ab32b8d476b02afd6f6501e4711/ranges.md
    static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x1100 ... 0x11FF, 0x20A9, 0x2329 ... 0x232A, 0x2630 ... 0x2637,
            0x268A ... 0x268F, 0x2E80 ... 0x2E99, 0x2E9B ... 0x2EF3, 0x2F00 ... 0x2FD5,
            0x2FF0 ... 0x303E, 0x3041 ... 0x3096, 0x3099 ... 0x30FF, 0x3105 ... 0x312F,
            0x3131 ... 0x318E, 0x3190 ... 0x31E5, 0x31EF ... 0x321E, 0x3220 ... 0x3247,
            0x3250 ... 0xA48C, 0xA490 ... 0xA4C6, 0xA960 ... 0xA97C, 0xAC00 ... 0xD7A3,
            0xD7B0 ... 0xD7C6, 0xD7CB ... 0xD7FB, 0xF900 ... 0xFAFF, 0xFE10 ... 0xFE19,
            0xFE30 ... 0xFE52, 0xFE54 ... 0xFE66, 0xFE68 ... 0xFE6B, 0xFF01 ... 0xFFBE,
            0xFFC2 ... 0xFFC7, 0xFFCA ... 0xFFCF, 0xFFD2 ... 0xFFD7, 0xFFDA ... 0xFFDC,
            0xFFE0 ... 0xFFE6, 0xFFE8 ... 0xFFEE, 0x16FE0 ... 0x16FE4, 0x16FF0 ... 0x16FF6,
            0x17000 ... 0x18CDA, 0x18CFF ... 0x18D20, 0x18D80 ... 0x18DF2, 0x18E00 ... 0x19191,
            0x191A0 ... 0x191D2, 0x1AFF0 ... 0x1AFF3, 0x1AFF5 ... 0x1AFFB, 0x1AFFD ... 0x1AFFE,
            0x1B000 ... 0x1B128, 0x1B132, 0x1B150 ... 0x1B152, 0x1B155,
            0x1B164 ... 0x1B168, 0x1B170 ... 0x1B2FB, 0x1D300 ... 0x1D356, 0x1D360 ... 0x1D376,
            0x1F1AE, 0x1F200, 0x1F202, 0x1F210 ... 0x1F219,
            0x1F21B ... 0x1F22E, 0x1F230 ... 0x1F231, 0x1F237, 0x1F23B,
            0x1F240 ... 0x1F248, 0x1F260 ... 0x1F265, 0x1F7DA, 0x20000 ... 0x3FFFD:
            return true
        default:
            return false
        }
    }

    static func isFullwidthQuoteBase(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x2018, 0x2019, 0x201C, 0x201D: return true
        default: return false
        }
    }
}
