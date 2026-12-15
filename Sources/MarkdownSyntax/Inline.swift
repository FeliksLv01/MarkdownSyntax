struct InlineParser {
    let references: [String: MarkdownDestination]
    let attributes: [String: String]
    let options: MarkdownOptions
    let recorder: UnsafeMutablePointer<SourceSpanRecorder>?

    init(
        references: [String: MarkdownDestination],
        attributes: [String: String],
        options: MarkdownOptions,
        recorder: UnsafeMutablePointer<SourceSpanRecorder>? = nil
    ) {
        self.references = references
        self.attributes = attributes
        self.options = options
        self.recorder = recorder
    }

    // Unchecked 256-byte L1-resident lookup table for inline syntax starters (zero bounds check, zero branch):
    // \n (10), ! (33), " (34), & (38), ' (39), * (42), - (45), . (46), < (60),
    // [ (91), \ (92), ^ (94), _ (95), ` (96), ~ (126)
    private nonisolated(unsafe) static let markerTable: UnsafePointer<UInt8> = {
        let p = UnsafeMutablePointer<UInt8>.allocate(capacity: 256)
        p.initialize(repeating: 0, count: 256)
        for byte in "\n!\"&'*-.<[\\^_`~".utf8 { p[Int(byte)] = 1 }
        return UnsafePointer(p)
    }()

    // Valid preceding ASCII bytes for bare autolinks:
    // \t (9), \n (10), ' ' (32), " (34), ' (39), ( (40), * (42), / (47), : (58), _ (95), ~ (126)
    private static let lowAutolinkPrevMask: UInt64 =
        (1 << 9) | (1 << 10) | (1 << 32) | (1 << 34) | (1 << 39) | (1 << 40) | (1 << 42) | (1 << 47) | (1 << 58)
    private static let highAutolinkPrevMask: UInt64 =
        (1 << (95 - 64)) | (1 << (126 - 64))

    @inline(__always)
    static func isMarker(_ byte: UInt8) -> Bool {
        markerTable[Int(byte)] != 0
    }

    @inline(__always)
    private static func isAutolinkBoundary(_ byte: UInt8) -> Bool {
        if byte >= 128 { return false }
        if byte < 64 {
            return (lowAutolinkPrevMask & (1 &<< byte)) != 0
        }
        return (highAutolinkPrevMask & (1 &<< (byte &- 64))) != 0
    }

    func parse(_ input: Bytes) -> [MarkdownInline] {
        var rejected = Set<Int>()
        return parse(input, depth: 0, sharedIndex: nil, rejected: &rejected)
    }

    private func parse(
        _ input: Bytes,
        depth: Int,
        sharedIndex: InlineIndex?,
        rejected: inout Set<Int>
    ) -> [MarkdownInline] {
        guard depth < 24 else { return [.text(input.string)] }
        let autoLinks =
            depth == 0 && options.contains(.autolinks)
            && (input.contains(ASCII.at) || input.contains(ASCII.colon) || input.contains(ASCII.dot))
        var candidates = AutolinkScanner()
        var delimiters = Delimiters()
        var i = input.startIndex
        // Build lookahead only on first use, starting at the current token.
        // The suffix keeps the same byte indices as the input.
        lazy var localIndex = InlineIndex(input[i...])
        @inline(__always)
        func activeIndex() -> InlineIndex {
            if let sharedIndex, sharedIndex.indexed { return sharedIndex }
            return localIndex
        }
        lazy var hasAngles = input[i...].contains(ASCII.gt)
        var start = i
        let end = input.endIndex
        let base = input.base
        var pending = [UInt8]()
        var noRawRbracketFrom = Int.max
        var noClosingRbracketFrom = Int.max
        var noClosingRparenFrom = Int.max
        var noClosingMathFrom = Int.max

        @inline(__always)
        func flush() {
            if pending.isEmpty {
                if start < i {
                    delimiters.nodes.append(.text(Bytes(base: base, start: start, end: i).string))
                }
            } else {
                if start < i {
                    Bytes(base: base, start: start, end: i).append(to: &pending)
                }
                delimiters.nodes.append(.text(String(decoding: pending, as: UTF8.self)))
                pending.removeAll(keepingCapacity: true)
            }
        }

        @inline(__always)
        func emit(_ node: MarkdownInline, through next: Int) {
            if let recorder {
                recorder.pointee.recordNode(node, start: i, end: next)
            }
            flush()
            delimiters.nodes.append(node)
            i = next
            start = next
        }

        func closingByte(_ target: UInt8, after pos: Int) -> Int? {
            if target == ASCII.rbracket && pos >= noClosingRbracketFrom { return nil }
            if target == ASCII.rparen && pos >= noClosingRparenFrom { return nil }
            var j = pos
            while j < end {
                if base[j] == target { return j }
                j += base[j] == ASCII.backslash ? 2 : 1
            }
            if target == ASCII.rbracket { noClosingRbracketFrom = min(noClosingRbracketFrom, pos) }
            if target == ASCII.rparen { noClosingRparenFrom = min(noClosingRparenFrom, pos) }
            return nil
        }

        func closingPair(_ b0: UInt8, _ b1: UInt8, after pos: Int) -> Int? {
            if b0 == ASCII.backslash && b1 == ASCII.rparen && pos >= noClosingMathFrom { return nil }
            var j = pos
            while j < end {
                if base[j] == b0 && j + 1 < end && base[j + 1] == b1 { return j }
                j += base[j] == ASCII.backslash ? 2 : 1
            }
            if b0 == ASCII.backslash && b1 == ASCII.rparen { noClosingMathFrom = min(noClosingMathFrom, pos) }
            return nil
        }

        func resolveTarget(text: Bytes, afterClose close: Int) -> (MarkdownDestination, Int)? {
            var next = close + 1
            if next < end && base[next] == ASCII.lparen, let (destination, k) = input[(next + 1)...].target(inline: true) {
                return (destination, k)
            }
            if !references.isEmpty {
                var key = text
                if next < end && base[next] == ASCII.lbracket, let k = closingByte(ASCII.rbracket, after: next + 1) {
                    if k > next + 1 { key = input[(next + 1) ..< k] }
                    next = k + 1
                }
                // Match the maximum label length accepted by BlockReader.definition.
                if key.count <= 999, let destination = references[key.referenceKey] {
                    return (destination, next)
                }
            }
            return nil
        }

        func attributeTarget(after close: Int) -> (String, Int)? {
            guard close + 1 < end else { return nil }
            let marker = base[close + 1]
            guard marker == ASCII.lparen || marker == ASCII.lbracket,
                let last = closingByte(marker == ASCII.lparen ? ASCII.rparen : ASCII.rbracket, after: close + 2)
            else { return nil }
            let value = input[(close + 2) ..< last]
            guard let raw = marker == ASCII.lparen ? value.string : attributes[value.referenceKey] else { return nil }
            return (raw, last + 1)
        }

        // Walk paired brackets inside out before recursing into deep labels.
        // Once a target is known to be nested, an enclosing link cannot win.
        // Images and opaque syntax may hide the inner link, so defer ambiguous
        // cases to the ordinary parser. Never retain speculative subtrees.
        func rejectNestedLinks(_ idx: InlineIndex) {
            var inner: (open: Int, end: Int)?
            var targetEnd = input.startIndex
            for open in idx.postOrderOpens {
                // Closing offsets increase in postorder. An enclosing opener
                // can precede the image even though its close follows the target.
                guard let close = idx.bracketClose(atOpen: open), close >= targetEnd, close < end else { continue }
                let label = open + 1
                if open > input.startIndex,
                    base[open - 1] == ASCII.bang || (options.contains(.attributes) && base[open - 1] == ASCII.caret)
                {
                    if let previous = inner, previous.open > open { inner = nil }
                    if base[open - 1] == ASCII.bang {
                        if let (_, next) = resolveTarget(text: input[label ..< close], afterClose: close) {
                            targetEnd = next
                        }
                    } else if let (_, next) = attributeTarget(after: close) {
                        targetEnd = next
                    }
                    continue
                }
                if options.contains(.footnotes), label < close, base[label] == ASCII.caret {
                    inner = nil
                    continue
                }
                guard let (_, next) = resolveTarget(text: input[label ..< close], afterClose: close) else { continue }
                if let previous = inner, previous.open > open, previous.end <= close {
                    let prefix = input[label ..< previous.open]
                    if !prefix.contains(ASCII.backslash) && !prefix.contains(ASCII.backtick) && !prefix.contains(ASCII.lt) {
                        rejected.insert(open)
                        inner = (open, previous.end)
                        continue
                    }
                }
                inner = (open, next)
            }
        }

        var checkedNesting = false
        while i < end {
            // Bare URLs and email addresses can start with an ordinary letter.
            if !autoLinks {
                let table = Self.markerTable
                while i < end && table[Int(base[i])] == 0 { i += 1 }
                if i == end { break }
            }
            let b = base[i]
            if b == ASCII.amp, let (value, n) = input[i...].entity() {
                Bytes(base: base, start: start, end: i).append(to: &pending)
                pending.append(contentsOf: value.utf8)
                i += n
                start = i
                continue
            }
            if b == ASCII.lt, hasAngles, let (node, n) = HTML.angle(input[i...]) {
                emit(node, through: i + n)
                continue
            }
            if autoLinks,
                i == input.startIndex || Self.isAutolinkBoundary(base[i - 1]),
                let candidate = candidates.token(input, at: i),
                let (node, n) = HTML.autolink(candidate)
            {
                emit(node, through: i + n)
                continue
            }
            if b == ASCII.lbracket, options.contains(.footnotes), input[i...].begins(ASCII.lbracket, ASCII.caret) {
                let searchFrom = i + 2
                if searchFrom < noRawRbracketFrom {
                    if let j = input[searchFrom...].firstIndex(of: ASCII.rbracket) {
                        if j > searchFrom {
                            emit(.footnoteReference(input[searchFrom ..< j].string), through: j + 1)
                            continue
                        }
                    } else {
                        noRawRbracketFrom = min(noRawRbracketFrom, searchFrom)
                    }
                }
            }
            if b == ASCII.caret, options.contains(.attributes), input[i...].begins(ASCII.caret, ASCII.lbracket) {
                let idx = activeIndex()
                if let mid = idx.bracket(input, after: i + 2), let (raw, next) = attributeTarget(after: mid) {
                    let content = parse(input[(i + 2) ..< mid], depth: depth + 1, sharedIndex: idx, rejected: &rejected)
                    emit(.attributes(raw, content), through: next)
                    continue
                }
            }
            if b == ASCII.lf && !options.contains(.preserveWhitespace) {
                let hard = i >= start + 2 && base[i - 1] == ASCII.space && base[i - 2] == ASCII.space
                let next = i + 1
                while i > start && base[i - 1] == ASCII.space { i -= 1 }
                emit(hard ? .hardBreak : .softBreak, through: next)
                continue
            }
            if b == ASCII.backslash && i + 1 < end {
                let next = base[i + 1]
                if next == ASCII.lf {
                    emit(.hardBreak, through: i + 2)
                    continue
                }
                if options.contains(.math), next == ASCII.lparen,
                    let close = closingPair(ASCII.backslash, ASCII.rparen, after: i + 2), close > i + 2
                {
                    emit(.math(input[(i + 2) ..< close].string), through: close + 2)
                    continue
                }
                if next.asciiPunctuation {
                    Bytes(base: base, start: start, end: i).append(to: &pending)
                    start = i + 1
                    i += 2
                    continue
                }
            } else if options.contains(.smart) && b == ASCII.minus && i + 1 < end && base[i + 1] == ASCII.minus {
                // CommonMark SmartyPants dash grouping: prefer em-dashes (3) when divisible by 3,
                // en-dashes (2) when even, otherwise minimize en-dashes (1 or 2) after em-dashes.
                let width = input[i...].countPrefix(ASCII.minus)
                let short = width % 3 == 0 ? 0 : (width % 2 == 0 ? width / 2 : (width % 3 == 2 ? 1 : 2))
                let longCount = (width - 2 * short) / 3
                Bytes(base: base, start: start, end: i).append(to: &pending)
                // "—" in UTF-8: E2 80 94; "–" in UTF-8: E2 80 93
                for _ in 0 ..< longCount {
                    pending.append(0xE2)
                    pending.append(0x80)
                    pending.append(0x94)
                }
                for _ in 0 ..< short {
                    pending.append(0xE2)
                    pending.append(0x80)
                    pending.append(0x93)
                }
                i += width
                start = i
                continue
            } else if b == ASCII.backtick {
                let ticks = input[i...].countPrefix(ASCII.backtick)
                if let j = activeIndex().codeEnd(input, at: i, width: ticks) {
                    let code = Self.decodeCodeSpan(input[(i + ticks) ..< j])
                    emit(ticks == 2 && options.contains(.symbols) ? .symbol(code) : .code(code), through: j + ticks)
                } else {
                    i += ticks
                }
                continue
            } else if b == ASCII.star || b == ASCII.underscore || (b == ASCII.tilde && options.contains(.strikethrough))
                || ((b == ASCII.quote || b == ASCII.apos) && options.contains(.smart))
            {
                let width = (b == ASCII.quote || b == ASCII.apos) ? 1 : input[i...].countPrefix(b)
                flush()
                delimiters.process(input, at: i, width: width, options: options, recorder: recorder)
                i += width
                start = i
                continue
            } else if b == ASCII.dot && options.contains(.smart) && input[i...].begins(ASCII.dot, ASCII.dot, ASCII.dot) {
                Bytes(base: base, start: start, end: i).append(to: &pending)
                // "…" in UTF-8: E2 80 A6
                pending.append(0xE2)
                pending.append(0x80)
                pending.append(0xA6)
                i += 3
                start = i
                continue
            } else if b == ASCII.lbracket || (b == ASCII.bang && i + 1 < end && base[i + 1] == ASCII.lbracket) {
                let isLink = b == ASCII.lbracket
                let idx = activeIndex()
                if depth == 0 && !checkedNesting && idx.maxBracketDepth >= 8 {
                    checkedNesting = true
                    rejectNestedLinks(idx)
                }
                if isLink && !rejected.isEmpty && rejected.contains(i) {
                    i += 1
                    continue
                }
                let label = i + (isLink ? 1 : 2)
                if let j = idx.bracket(input, after: label) {
                    let text = input[label ..< j]
                    if let (target, next) = resolveTarget(text: text, afterClose: j) {
                        let content: [MarkdownInline]
                        var pos = label
                        while pos < j && Self.markerTable[Int(base[pos])] == 0 { pos += 1 }
                        if pos == j {
                            content = text.isEmpty ? [] : [.text(text.string)]
                        } else {
                            let spanStart = recorder?.pointee.spans.count ?? 0
                            content = parse(text, depth: depth + 1, sharedIndex: idx, rejected: &rejected)
                            if isLink && content.contains(where: \.containsLink) {
                                recorder?.pointee.spans.removeSubrange(spanStart...)
                                rejected.insert(i)
                                i += 1
                                continue
                            }
                        }
                        emit(isLink ? .link(target, label: content) : .image(target, alt: content), through: next)
                        continue
                    }
                }
            }
            i += 1
        }
        if delimiters.nodes.isEmpty && pending.isEmpty {
            return start < end ? [.text(Bytes(base: base, start: start, end: end).string)] : []
        }
        flush()
        return delimiters.resolved()
    }

    /// Decode a code span in UTF-8: replace LF with space and strip one leading/trailing
    /// space when both ends are space and the content is not all spaces.
    @inline(__always)
    private static func decodeCodeSpan(_ slice: Bytes) -> String {
        if !slice.contains(ASCII.lf) {
            var span = slice
            if span.count >= 2 && span.first == ASCII.space && span.last == ASCII.space {
                var allSpaces = true
                var k = span.startIndex
                while k < span.endIndex {
                    if span[k] != ASCII.space {
                        allSpaces = false
                        break
                    }
                    k += 1
                }
                if !allSpaces { span = span.dropFirst().dropLast() }
            }
            return span.string
        }
        var buf = [UInt8](repeating: 0, count: slice.count)
        var allSpaces = true
        for k in 0 ..< slice.count {
            let byte = slice[slice.startIndex + k]
            let mapped = byte == ASCII.lf ? ASCII.space : byte
            if mapped != ASCII.space { allSpaces = false }
            buf[k] = mapped
        }
        if buf.count >= 2 && buf[0] == ASCII.space && buf[buf.count - 1] == ASCII.space && !allSpaces {
            return buf.withUnsafeBufferPointer { Bytes($0, start: 1, end: buf.count - 1).string }
        }
        return String(decoding: buf, as: UTF8.self)
    }
}

extension Bytes {
    var referenceKey: String {
        // Fast ASCII path: collapse whitespace runs to a single space and lowercase in one pass.
        var out = [UInt8]()
        out.reserveCapacity(count)
        var i = startIndex
        let end = endIndex
        var inSpace = true
        while i < end {
            let b = self[i]
            if b >= 128 {
                return string.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
            }
            if b == ASCII.space || b == ASCII.tab || b == ASCII.lf || b == ASCII.cr || b == ASCII.vt || b == ASCII.ff {
                if !inSpace {
                    out.append(ASCII.space)
                    inSpace = true
                }
            } else {
                out.append((b >= 65 && b <= 90) ? (b | 32) : b)
                inSpace = false
            }
            i += 1
        }
        if out.last == ASCII.space { out.removeLast() }
        return String(decoding: out, as: UTF8.self)
    }
}
