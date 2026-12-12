import Foundation

struct InlineParser {
    let references: [String: MarkdownDestination]

    func parse(_ input: Bytes, depth: Int = 0) -> [MarkdownInline] {
        guard depth < 24 else { return [.text(input.string)] }
        var output = [MarkdownInline]()
        var i = input.startIndex
        var start = i
        let end = input.endIndex
        var pending = ""
        func flush() {
            if start < i { pending += input[start ..< i].string }
            if !pending.isEmpty {
                output.append(.text(pending))
                pending = ""
            }
        }
        func emit(_ node: MarkdownInline, through next: Int) {
            flush()
            output.append(node)
            i = next
            start = next
        }
        func closing(_ token: String, after index: Int) -> Int? {
            var j = index
            while j < end {
                if input[j] == token.utf8.first && input[j...].begins(token) { return j }
                j += input[j] == 92 ? 2 : 1
            }
            return nil
        }
        while i < end {
            let b = input[i]
            if b == 92 && i + 1 < end {
                let next = input[i + 1]
                if next == 40, let close = closing("\\)", after: i + 2), close > i + 2 {
                    emit(.math(input[(i + 2) ..< close].string), through: close + 2)
                    continue
                }
                if (33 ... 47).contains(next) || (58 ... 64).contains(next)
                    || (91 ... 96).contains(next) || (123 ... 126).contains(next)
                {
                    pending += input[start ..< i].string
                    start = i + 1
                    i += 2
                    continue
                }
            } else if b == 45 && i + 1 < end && input[i + 1] == 45 {
                let width = input[i...].prefix { $0 == 45 }.count
                let short = width % 3 == 0 ? 0 : (width % 2 == 0 ? width / 2 : (width % 3 == 2 ? 1 : 2))
                pending += input[start ..< i].string
                pending += String(repeating: "—", count: (width - 2 * short) / 3)
                pending += String(repeating: "–", count: short)
                i += width
                start = i
                continue
            } else if b == 96 {
                let ticks = input[i...].prefix { $0 == 96 }.count
                var j = i + ticks
                while j < end {
                    if input[j] != 96 {
                        j += 1
                        continue
                    }
                    let width = input[j...].prefix { $0 == 96 }.count
                    if width == ticks { break }
                    j += width
                }
                if j < end {
                    var code = input[(i + ticks) ..< j]
                    if code.first == 32 && code.last == 32 && !code.trimmed.isEmpty { code = code.dropFirst().dropLast() }
                    emit(ticks == 2 ? .symbol(code.string) : .code(code.string), through: j + ticks)
                } else {
                    i += ticks
                }
                continue
            } else if b == 42 || b == 95 || b == 126 {
                let double = i + 1 < end && input[i + 1] == b
                if b == 126 && !double {
                    i += 1
                    continue
                }
                let width = double ? 2 : 1
                let token = input[i ..< (i + width)].string
                if i + width < end, input[i + width] != 32,
                    let j = closing(token, after: i + width), j > i + width, input[j - 1] != 32
                {
                    let content = parse(input[(i + width) ..< j], depth: depth + 1)
                    emit(b == 126 ? .strikethrough(content) : (double ? .strong(content) : .emphasis(content)), through: j + width)
                    continue
                }
                i += width
                continue
            } else if b == 91 || (b == 33 && i + 1 < end && input[i + 1] == 91) {
                let label = i + (b == 33 ? 2 : 1)
                if let j = closing("]", after: label) {
                    let text = input[label ..< j]
                    var next = j + 1
                    var target: MarkdownDestination?
                    if next < end && input[next] == 40, let k = closing(")", after: next + 1) {
                        target = MarkdownDestination(input[(next + 1) ..< k])
                        next = k + 1
                    } else if !references.isEmpty {
                        var key = text
                        if next < end && input[next] == 91, let k = closing("]", after: next + 1) {
                            if k > next + 1 { key = input[(next + 1) ..< k] }
                            next = k + 1
                        }
                        target = references[key.referenceKey]
                    }
                    if let target {
                        let content = parse(text, depth: depth + 1)
                        emit(b == 33 ? .image(target, alt: content) : .link(target, label: content), through: next)
                        continue
                    }
                }
            }
            i += 1
        }
        flush()
        return output
    }
}

extension Bytes {
    var referenceKey: String {
        string.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }
}

extension MarkdownDestination {
    init?(_ bytes: Bytes) {
        let raw = bytes.trimmed
        let url: Bytes
        let suffix: Bytes
        if raw.first == 60, let close = raw.firstIndex(of: 62) {
            url = raw.dropFirst()[..<close]
            suffix = raw[(close + 1)...].trimmed
        } else {
            url = raw.prefix { $0 != 32 && $0 != 9 }
            suffix = raw.dropFirst(url.count).trimmed
        }
        var title: String?
        if !suffix.isEmpty {
            guard suffix.count >= 2, suffix.first == suffix.last,
                suffix.first == 34 || suffix.first == 39
            else { return nil }
            title = suffix.dropFirst().dropLast().string
        }
        self.init(url: url.string, title: title)
    }
}
