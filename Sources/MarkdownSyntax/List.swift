struct ListMarker {
    let delimiter: UInt8
    let start: Int?
    let indent: Int
    let contentOffset: Int

    init?(_ line: Bytes) {
        let indent = line.countPrefix(ASCII.space)
        var i = line.startIndex + indent
        let end = line.endIndex
        var digits = 0
        var number = 0
        while i < end && digits < 9 {
            let b = line[i]
            guard b >= ASCII.zero && b <= ASCII.nine else { break }
            number = number * 10 + Int(b - ASCII.zero)
            digits += 1
            i += 1
        }
        guard i < end else { return nil }
        let mark = line[i]
        if digits == 0 {
            guard mark == ASCII.minus || mark == ASCII.plus || mark == ASCII.star else { return nil }
            start = nil
        } else {
            guard mark == ASCII.dot || mark == ASCII.rparen else { return nil }
            start = number
        }
        let tail = line[(i + 1)...]
        guard tail.isEmpty || tail.first == ASCII.space || tail.first == ASCII.tab else { return nil }
        self.indent = indent
        self.delimiter = mark
        let spaces = tail.countPrefix(ASCII.space)
        contentOffset = indent + digits + 1 + (spaces > 4 || tail.isBlank ? 1 : max(1, spaces))
    }
}

extension BlockReader {
    mutating func list(
        _ lines: ArraySlice<Bytes>, index i: inout Int, marker: ListMarker, depth: Int, resuming: Continuation? = nil
    ) -> Outline {
        var items = [(Bool?, [Outline])]()
        var loose = false
        while i < lines.endIndex {
            let resumeItem = items.isEmpty ? resuming : nil
            let m: ListMarker
            var first = lines[i]
            if resumeItem != nil {
                m = marker
            } else {
                guard let next = ListMarker(first), next.delimiter == marker.delimiter,
                    next.indent < 4, !Self.rule(first)
                else { break }
                m = next
                first = first.dropFirst(m.contentOffset)
            }
            var checked: Bool?
            if resumeItem == nil, options.contains(.tasks), first.count >= 4,
                first[first.startIndex] == ASCII.lbracket,
                first[first.startIndex + 2] == ASCII.rbracket,
                first[first.startIndex + 3] == ASCII.space || first[first.startIndex + 3] == ASCII.tab
            {
                let mark = first[first.startIndex + 1]
                if mark == ASCII.space || mark == ASCII.lowerX || mark == ASCII.upperX {
                    checked = mark != ASCII.space
                    first = first.dropFirst(4)
                }
            }
            var body = [first]
            var lastLazy = resumeItem.map { LazyLine(index: 0, context: $0) }
            i += 1
            while i < lines.endIndex {
                let next = lines[i]
                if next.isBlank {
                    body.append(next.dropFirst(min(m.contentOffset, next.countPrefix(ASCII.space))))
                } else if next.count >= m.contentOffset, next.countPrefix(ASCII.space) >= m.contentOffset,
                    !isLazyContinuation(next)
                {
                    if first.isEmpty && body.count > 1 && body[1].isBlank { break }
                    let continuation = next.dropFirst(m.contentOffset)
                    if body.last?.isBlank == true && body.count > 1 {
                        let previous = body.last(where: { !$0.isBlank })
                        let deeper = previous.flatMap(ListMarker.init).map { continuation.countPrefix(ASCII.space) >= $0.contentOffset } ?? false
                        if !deeper && !first.hasFourSpaces && !first.begins(ASCII.backtick, ASCII.backtick, ASCII.backtick) { loose = true }
                        if first.hasFourSpaces && !continuation.hasFourSpaces { loose = true }
                        if first.begins(ASCII.backtick, ASCII.backtick, ASCII.backtick)
                            && previous?.trimmed.begins(ASCII.backtick, ASCII.backtick, ASCII.backtick) == true
                        {
                            loose = true
                        }
                    }
                    body.append(continuation)
                } else if !interrupts(next), next.hasFourSpaces || ListMarker(next) == nil,
                    canContinue(body, after: &lastLazy, depth: depth + 1)
                {
                    markLazyContinuation(next)
                    body.append(next)
                } else {
                    break
                }
                i += 1
            }
            if body.count > 1 && body.last!.isBlank && i < lines.endIndex && ListMarker(lines[i])?.delimiter == marker.delimiter {
                loose = true
            }
            items.append((checked, blocks(body[...], depth: depth + 1, resuming: resumeItem)))
            if let child = openParagraph { openParagraph = .item(m, child) }
        }
        return .list(marker.start, loose, items)
    }
}
