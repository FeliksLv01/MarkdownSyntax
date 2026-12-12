import Foundation

extension Bytes {
    /// Return the first unescaped occurrence outside balanced constructs.
    func closingBracket() -> Int? {
        var cursor = startIndex
        var nesting = 0
        while cursor < endIndex {
            switch self[cursor] {
            case 92:
                cursor += 2
                continue
            case 91: nesting += 1
            case 93:
                if nesting == 0 { return cursor }
                nesting -= 1
            case 60:
                if let (_, length) = HTML.angle(self[cursor...]) {
                    cursor += length
                    continue
                }
            case 96:
                let size = self[cursor...].prefix { $0 == 96 }.count
                cursor += size
                if let close = self[cursor...].codeEnd(width: size) { cursor = close + size }
                continue
            default: break
            }
            cursor += 1
        }
        return nil
    }
    func codeEnd(width: Int) -> Int? {
        var j = startIndex
        while j < endIndex {
            if self[j] != 96 {
                j += 1
                continue
            }
            let count = self[j...].prefix { $0 == 96 }.count
            if count == width { return j }
            j += count
        }
        return nil
    }
    var skipSpace: Bytes { drop(while: { $0 == 32 || $0 == 9 || $0 == 10 }) }
    func target(inline: Bool) -> (MarkdownDestination, Int)? {
        let s = skipSpace
        var pos = s.startIndex
        let angle = s.first == 60
        if angle { pos += 1 }
        let start = pos
        var nesting = 0
        while pos < endIndex {
            let c = self[pos]
            if c == 92, pos + 1 < endIndex, self[pos + 1].asciiPunctuation {
                pos += 2
                continue
            }
            if angle {
                if c == 62 { break }
                if c == 10 || c == 60 { return nil }
            } else {
                if c <= 32 { break }
                if c == 40 {
                    nesting += 1
                    if nesting > 32 { return nil }
                }
                if c == 41 {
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
        if rest.startIndex != pos, let open = rest.first, open == 34 || open == 39 || open == 40 {
            let close: UInt8 = open == 40 ? 41 : open
            let begin = rest.startIndex + 1
            var j = begin
            while j < endIndex && self[j] != close {
                if open == 40 && self[j] == open { return nil }
                if self[j] == 92 && j + 1 < endIndex { j += 1 }
                j += 1
            }
            guard j < endIndex else { return nil }
            title = self[begin ..< j].unescaped
            rest = self[(j + 1)...].skipSpace
        }
        guard inline ? rest.first == 41 : rest.isEmpty else { return nil }
        return (MarkdownDestination(url: url, title: title), rest.startIndex + (inline ? 1 : 0))
    }
}

extension MarkdownInline {
    var containsLink: Bool {
        switch self {
        case .link: return true
        case .emphasis(let c), .strong(let c), .strikethrough(let c): return c.contains(where: \.containsLink)
        default: return false
        }
    }
}
