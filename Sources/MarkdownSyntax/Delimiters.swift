/// Resolve delimiter runs after opaque inline tokens have been recognized.
/// An opener retains its original length for CommonMark's multiple-of-three rule.
struct Delimiters {
    struct Run {
        let byte: UInt8
        let length: Int
        let index: Int
        let canClose: Bool
        var remaining: Int
    }
    var stack = [Run]()
    // A repeated closer cannot match a prefix that already failed under
    // the same flanking and length rules. Clear the hint whenever we pop.
    private var miss: (byte: UInt8, opens: Bool, width: Int, count: Int)?

    var quotes = [UInt8: Int]()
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
        if slice.count == 1 { return [slice[slice.startIndex]] }
        var result = [MarkdownInline]()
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

    mutating func process(_ input: Bytes, at i: Int, width: Int, options: MarkdownOptions) {
        let b = input[i]
        let before: UInt8 = i == input.startIndex ? 32 : input[i - 1]
        let after: UInt8 = i + width == input.endIndex ? 32 : input[i + width]
        func flags(_ byte: UInt8, previous: Bool) -> (Bool, Bool) {
            if byte < 128 { return (byte <= 32, byte.asciiPunctuation) }
            let scalar = previous ? input[..<i].suffix(4).string.unicodeScalars.last : input[(i + width)...].prefix(4).string.unicodeScalars.first
            guard let s = scalar else { return (false, false) }
            return (s.properties.isWhitespace, s.properties.generalCategory == .otherPunctuation || s.properties.generalCategory == .openPunctuation || s.properties.generalCategory == .closePunctuation)
        }
        let (ws1, p1) = flags(before, previous: true)
        let (ws2, p2) = flags(after, previous: false)
        let left = !ws2 && (!p2 || ws1 || p1)
        let right = !ws1 && (!p1 || ws2 || p2)
        if b == 39 || b == 34 {
            let canOpen = left && !right && before != 93 && before != 41
            if right, let pos = quotes.removeValue(forKey: b), pos < nodes.count {
                nodes[pos] = .text(b == 39 ? "‘" : "“")
            } else if canOpen {
                quotes[b] = nodes.count
            }
            nodes.append(.text(b == 39 ? "’" : canOpen ? "“" : "”"))
            return
        }
        let opens = left && (b != 95 || !right || p1)
        let closes = right && (b != 95 || !left || p2)
        func raw(_ count: Int) -> MarkdownInline { .text(String(repeating: String(UnicodeScalar(b)), count: count)) }
        if b == 126 && (width > 2 || (width == 1 && !options.contains(.singleTilde))) {
            nodes.append(raw(width))
            return
        }
        // A single run can otherwise form an arbitrarily deep tree on destruction.
        if width > 512 && !options.contains(.extendedNesting) {
            nodes.append(raw(width))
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
                    if b == 126 { return opener.length == width }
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
            quotes = quotes.filter { $0.value < opener.index }
            opener.remaining -= used
            remaining -= used
            if opener.remaining > 0 {
                stack.append(opener)
                nodes.append(raw(opener.remaining))
            }
            nodes.append(b == 126 ? .strikethrough(content) : used == 2 ? .strong(content) : .emphasis(content))
        }
        if remaining > 0 {
            if opens && (options.contains(.extendedNesting) || stack.count < 256) {
                stack.append(Run(byte: b, length: width, index: nodes.count, canClose: closes, remaining: remaining))
            }
            nodes.append(raw(remaining))
        }
    }
}
