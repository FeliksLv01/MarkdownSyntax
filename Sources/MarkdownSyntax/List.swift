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
        let spaces = tail.prefix { $0 == 32 }.count
        contentOffset = indent + digits.count + 1 + (spaces > 4 || tail.trimmed.isEmpty ? 1 : max(1, spaces))
    }
}

extension BlockReader {
    mutating func list(_ lines: ArraySlice<Bytes>, index i: inout Int, marker: ListMarker, depth: Int) -> Outline {
        var items = [(Bool?, [Outline])]()
        var loose = false
        while i < lines.endIndex, let m = ListMarker(lines[i]),
            m.delimiter == marker.delimiter && m.indent < 4 && !Self.rule(lines[i])
        {
            var first = lines[i].dropFirst(m.contentOffset)
            var checked: Bool?
            if options.contains(.tasks), first.begins("[ ] ") || first.begins("[x] ") || first.begins("[X] ") {
                checked = !first.begins("[ ] ")
                first = first.dropFirst(4)
            }
            var body = [first]
            i += 1
            while i < lines.endIndex {
                let next = lines[i]
                if next.isBlank {
                    body.append(next.dropFirst(min(m.contentOffset, next.prefix { $0 == 32 }.count)))
                } else if next.count >= m.contentOffset && next.prefix(m.contentOffset).allSatisfy({ $0 == 32 }) {
                    if first.isEmpty && body.count > 1 && body[1].trimmed.isEmpty { break }
                    let continuation = next.dropFirst(m.contentOffset)
                    if body.last?.isBlank == true && body.count > 1 {
                        let previous = body.last(where: { !$0.trimmed.isEmpty })
                        let deeper = previous.flatMap(ListMarker.init).map { continuation.prefix(while: { $0 == 32 }).count >= $0.contentOffset } ?? false
                        if !deeper && !first.begins("    ") && !first.begins("```") { loose = true }
                        if first.begins("    ") && !continuation.begins("    ") { loose = true }
                        if first.begins("```") && previous?.trimmed.begins("```") == true { loose = true }
                    }
                    body.append(continuation)
                } else if !Self.interrupts(next), !body.last!.trimmed.isEmpty, !first.begins("    "), ListMarker(next) == nil || next.begins("    ") {
                    body.append(next)
                } else {
                    break
                }
                i += 1
            }
            if body.count > 1 && body.last!.trimmed.isEmpty && i < lines.endIndex && ListMarker(lines[i])?.delimiter == marker.delimiter {
                loose = true
            }
            items.append((checked, blocks(body[...], depth: depth + 1)))
        }
        return .list(marker.start, loose, items)
    }
}
