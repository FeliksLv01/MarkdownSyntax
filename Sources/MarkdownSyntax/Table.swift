extension BlockReader {
    static func cells(_ s: Bytes) -> [Bytes] {
        var body = s
        if body.first == 124 { body = body.dropFirst() }
        if body.last == 124 { body = body.dropLast() }
        if !body.contains(92) { return body.split(separator: 124, omittingEmptySubsequences: false).map(\.trimmed) }
        var cells = [Bytes]()
        var current = [UInt8]()
        for byte in body {
            if byte == 124 && current.last == 92 {
                current.removeLast()
                current.append(byte)
            } else if byte == 124 {
                cells.append(current[...].trimmed)
                current = []
            } else {
                current.append(byte)
            }
        }
        cells.append(current[...].trimmed)
        return cells
    }

    static func tableAlignment(_ s: Bytes) -> [MarkdownTable.Alignment]? {
        guard s.contains(124) else {
            let trimmed = s.drop(while: { $0 == 45 })
            if s.first == 45 && !trimmed.isEmpty && trimmed.allSatisfy({ $0 == 11 || $0 == 12 }) { return [.unspecified] }
            return nil
        }
        var alignment = [MarkdownTable.Alignment]()
        for cell in cells(s) {
            let left = cell.first == 58, right = cell.last == 58
            let dashes = cell.dropFirst(left ? 1 : 0).dropLast(right ? 1 : 0)
            guard !dashes.isEmpty, dashes.allSatisfy({ $0 == 45 }) else { return nil }
            alignment.append(left ? (right ? .center : .left) : (right ? .right : .unspecified))
        }
        return alignment.isEmpty ? nil : alignment
    }
}
