extension Bytes {
    /// Return the first unescaped `]` outside balanced constructs (code spans, HTML, nested brackets).
    func closingBracket() -> Int? {
        var cursor = startIndex
        var nesting = 0
        while cursor < endIndex {
            switch self[cursor] {
            case ASCII.backslash:
                cursor += 2
                continue
            case ASCII.lbracket:
                nesting += 1
            case ASCII.rbracket:
                if nesting == 0 { return cursor }
                nesting -= 1
            case ASCII.lt:
                if let (_, length) = HTML.angle(self[cursor...]) {
                    cursor += length
                    continue
                }
            case ASCII.backtick:
                let size = self[cursor...].countPrefix(ASCII.backtick)
                cursor += size
                if let close = self[cursor...].codeEnd(width: size) { cursor = close + size }
                continue
            default:
                break
            }
            cursor += 1
        }
        return nil
    }

    func codeEnd(width: Int) -> Int? {
        var j = startIndex
        while j < endIndex {
            if self[j] != ASCII.backtick {
                j += 1
                continue
            }
            let count = self[j...].countPrefix(ASCII.backtick)
            if count == width { return j }
            j += count
        }
        return nil
    }

    @inline(__always)
    var skipSpace: Bytes {
        var i = startIndex
        while i < endIndex {
            let b = self[i]
            if b != ASCII.space && b != ASCII.tab && b != ASCII.lf { break }
            i += 1
        }
        return self[i...]
    }

    func target(inline: Bool) -> (MarkdownDestination, Int)? {
        let s = skipSpace
        var pos = s.startIndex
        let angle = s.first == ASCII.lt
        if angle { pos += 1 }
        let start = pos
        var nesting = 0
        while pos < endIndex {
            let c = self[pos]
            if c == ASCII.backslash, pos + 1 < endIndex, self[pos + 1].asciiPunctuation {
                pos += 2
                continue
            }
            if angle {
                if c == ASCII.gt { break }
                if c == ASCII.lf || c == ASCII.lt { return nil }
            } else {
                if c <= ASCII.space { break }
                if c == ASCII.lparen {
                    nesting += 1
                    if nesting > 32 { return nil }
                }
                if c == ASCII.rparen {
                    if nesting == 0 { break }
                    nesting -= 1
                }
            }
            pos += 1
        }
        if nesting != 0 || (angle && pos == endIndex) || (!inline && !angle && pos == start) { return nil }
        let url = self[start ..< pos].unescaped
        if angle { pos += 1 }
        var rest = self[pos...].skipSpace
        var title: String?
        if rest.startIndex != pos, let open = rest.first, open == ASCII.quote || open == ASCII.apos || open == ASCII.lparen {
            let close: UInt8 = open == ASCII.lparen ? ASCII.rparen : open
            let begin = rest.startIndex + 1
            var j = begin
            while j < endIndex && self[j] != close {
                if open == ASCII.lparen && self[j] == open { return nil }
                if self[j] == ASCII.backslash && j + 1 < endIndex { j += 1 }
                j += 1
            }
            guard j < endIndex else { return nil }
            title = self[begin ..< j].unescaped
            rest = self[(j + 1)...].skipSpace
        }
        guard inline ? rest.first == ASCII.rparen : rest.isEmpty else { return nil }
        return (MarkdownDestination(url: url, title: title), rest.startIndex + (inline ? 1 : 0))
    }
}

extension MarkdownInline {
    var containsLink: Bool {
        switch self {
        case .link: return true
        case .emphasis(let c), .strong(let c), .strikethrough(let c), .attributes(_, let c):
            return c.contains(where: \.containsLink)
        default: return false
        }
    }
}
