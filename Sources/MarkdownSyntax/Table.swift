extension BlockReader {
    /// Count pipe-delimited cells without allocating when only validating column counts.
    static func cellCount(_ s: Bytes) -> Int {
        var body = s
        if body.first == ASCII.pipe { body = body.dropFirst() }
        if body.last == ASCII.pipe { body = body.dropLast() }
        var count = 1
        var i = body.startIndex
        let end = body.endIndex
        var escaped = false
        while i < end {
            let b = body[i]
            if escaped {
                escaped = false
            } else if b == ASCII.pipe {
                count += 1
            } else if b == ASCII.backslash {
                escaped = true
            }
            i += 1
        }
        return count
    }

    /// Parse cells of a table row directly with the inline parser, avoiding intermediate copies when unescaped.
    static func parseRow(_ s: Bytes, columnCount: Int, parser: InlineParser) -> MarkdownTable.Row {
        var body = s
        if body.first == ASCII.pipe { body = body.dropFirst() }
        if body.last == ASCII.pipe { body = body.dropLast() }
        var row = MarkdownTable.Row()
        row.reserveCapacity(columnCount)
        if !body.contains(ASCII.backslash) {
            var start = body.startIndex
            var i = start
            let end = body.endIndex
            while i < end && row.count < columnCount {
                if body[i] == ASCII.pipe {
                    row.append(parser.parse(body[start ..< i].trimmed))
                    start = i + 1
                }
                i += 1
            }
            if row.count < columnCount {
                row.append(parser.parse(body[start ..< end].trimmed))
            }
        } else {
            var current = [UInt8]()
            var i = body.startIndex
            let end = body.endIndex
            var escaped = false
            while i < end && row.count < columnCount {
                let b = body[i]
                if escaped {
                    if b == ASCII.pipe {
                        current.removeLast()
                        current.append(b)
                    } else {
                        current.append(b)
                    }
                    escaped = false
                } else if b == ASCII.pipe {
                    let cell = current.withUnsafeBufferPointer { parser.parse(Bytes($0).trimmed) }
                    row.append(cell)
                    current.removeAll(keepingCapacity: true)
                } else {
                    current.append(b)
                    if b == ASCII.backslash { escaped = true }
                }
                i += 1
            }
            if row.count < columnCount {
                let cell = current.withUnsafeBufferPointer { parser.parse(Bytes($0).trimmed) }
                row.append(cell)
            }
        }
        while row.count < columnCount { row.append([]) }
        return row
    }

    static func tableAlignment(_ s: Bytes) -> [MarkdownTable.Alignment]? {
        guard s.contains(ASCII.pipe) else {
            // Single-column delimiter row with trailing vertical tab / form feed (cmark-gfm edge case).
            let dashes = s.countPrefix(ASCII.minus)
            guard dashes > 0 else { return nil }
            let rest = s.dropFirst(dashes)
            if !rest.isEmpty && rest.allSatisfy({ $0 == ASCII.vt || $0 == ASCII.ff }) {
                return [.unspecified]
            }
            return nil
        }
        var body = s
        if body.first == ASCII.pipe { body = body.dropFirst() }
        if body.last == ASCII.pipe { body = body.dropLast() }
        var alignment = [MarkdownTable.Alignment]()
        var start = body.startIndex
        let end = body.endIndex
        var i = start
        while i <= end {
            if i == end || body[i] == ASCII.pipe {
                let cell = body[start ..< i].trimmed
                let left = cell.first == ASCII.colon
                let right = cell.last == ASCII.colon
                let dashes = cell.dropFirst(left ? 1 : 0).dropLast(right ? 1 : 0)
                guard !dashes.isEmpty, dashes.countPrefix(ASCII.minus) == dashes.count else { return nil }
                alignment.append(left ? (right ? .center : .left) : (right ? .right : .unspecified))
                start = i + 1
            }
            i += 1
        }
        return alignment.isEmpty ? nil : alignment
    }
}
