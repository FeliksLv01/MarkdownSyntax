extension BlockReader {
    static func cells(_ s: Bytes) -> [Bytes] {
        var body = s
        if body.first == 124 { body = body.dropFirst() }
        if body.last == 124 { body = body.dropLast() }
        return body.split(separator: 124, omittingEmptySubsequences: false).map(\.trimmed)
    }

    static func tableAlignment(_ s: Bytes) -> [MarkdownTable.Alignment]? {
        guard s.contains(124) else { return nil }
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
