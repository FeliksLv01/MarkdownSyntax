struct ListMarker {
    let delimiter: UInt8
    let start: Int?
    let indent: Int
    let contentOffset: Int

    init?(_ line: Bytes) {
        let s = line.drop(while: { $0 == 32 })
        let digits = s.prefix(9).prefix { (48 ... 57).contains($0) }
        let rest = s.dropFirst(digits.count)
        guard let mark = rest.first else { return nil }
        if digits.isEmpty {
            guard mark == 45 || mark == 43 || mark == 42 else { return nil }
            start = nil
        } else {
            guard mark == 46 || mark == 41 else { return nil }
            start = Int(digits.string)
        }
        let tail = rest.dropFirst()
        guard tail.isEmpty || tail.first == 32 || tail.first == 9 else { return nil }
        indent = line.count - s.count
        delimiter = mark
        contentOffset = indent + digits.count + 2
    }
}

extension BlockReader {
    mutating func list(_ lines: ArraySlice<Bytes>, index i: inout Int, marker: ListMarker, depth: Int) -> Outline {
        var items = [(Bool?, [Outline])]()
        while i < lines.endIndex, let m = ListMarker(lines[i]),
            m.delimiter == marker.delimiter && m.indent == marker.indent
        {
            var first = lines[i].dropFirst(m.contentOffset)
            var checked: Bool?
            if first.begins("[ ] ") || first.begins("[x] ") || first.begins("[X] ") {
                checked = !first.begins("[ ] ")
                first = first.dropFirst(4)
            }
            var body = [first]
            i += 1
            while i < lines.endIndex {
                let next = lines[i]
                if next.trimmed.isEmpty {
                    body.append(next)
                } else if next.prefix(while: { $0 == 32 }).count >= m.contentOffset {
                    body.append(next.dropFirst(m.contentOffset))
                } else {
                    break
                }
                i += 1
            }
            items.append((checked, blocks(body[...], depth: depth + 1)))
        }
        return .list(marker.start, items)
    }
}
