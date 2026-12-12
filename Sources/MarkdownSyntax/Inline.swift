import Foundation

struct InlineParser {
    let references: [String: MarkdownDestination]
    let attributes: [String: String]
    let options: MarkdownOptions

    // Only ASCII bytes can begin inline syntax. UTF-8 continuation bytes
    // always stay in the current text run.
    private static let markers: [Bool] = {
        var table = [Bool](repeating: false, count: 256)
        for byte in "\n!\"&'*-.<[\\^_`~".utf8 { table[Int(byte)] = true }
        return table
    }()

    func parse(_ input: Bytes, depth: Int = 0) -> [MarkdownInline] {
        guard depth < 24 else { return [.text(input.string)] }
        let autoLinks =
            depth == 0 && options.contains(.autolinks)
            && (input.contains(64) || input.contains(58) || input.contains(46))
        var candidates = AutolinkScanner()
        var delimiters = Delimiters()
        var i = input.startIndex
        // Build lookahead only on first use, starting at the current token.
        // The suffix keeps the same byte indices as the input.
        lazy var index = InlineIndex(input[i...])
        lazy var hasAngles = input[i...].contains(62)
        var start = i
        let end = input.endIndex
        var pending = ""
        func flush() {
            if start < i { pending += input[start ..< i].string }
            if !pending.isEmpty {
                delimiters.nodes.append(.text(pending))
                pending = ""
            }
        }
        func emit(_ node: MarkdownInline, through next: Int) {
            flush()
            delimiters.nodes.append(node)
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
            // Bare URLs and email addresses can start with an ordinary letter.
            if !autoLinks {
                while i < end && !Self.markers[Int(input[i])] { i += 1 }
                if i == end { break }
            }
            let b = input[i]
            if b == 38, let (value, n) = input[i...].entity() {
                pending += input[start ..< i].string + value
                i += n
                start = i
                continue
            }
            if b == 60, hasAngles, let (node, n) = HTML.angle(input[i...]) {
                emit(node, through: i + n)
                continue
            }
            if autoLinks,
                i == input.startIndex || [32, 9, 10, 40, 47, 58, 42, 126, 95, 34, 39].contains(input[i - 1]),
                let candidate = candidates.token(input, at: i),
                let (node, n) = HTML.autolink(candidate)
            {
                emit(node, through: i + n)
                continue
            }
            if options.contains(.footnotes), input[i...].begins("[^"), let j = input[(i + 2)...].firstIndex(of: 93), j > i + 2 {
                emit(.footnoteReference(input[(i + 2) ..< j].string), through: j + 1)
                continue
            }
            if b == 94 && options.contains(.attributes) && input[i...].begins("^["),
                let mid = closing("]", after: i + 2), mid + 1 < end
            {
                let marker = input[mid + 1]
                if marker == 40 || marker == 91, let last = closing(marker == 40 ? ")" : "]", after: mid + 2) {
                    let value = input[(mid + 2) ..< last]
                    if let raw = marker == 40 ? value.string : attributes[value.referenceKey] {
                        emit(.attributes(raw, parse(input[(i + 2) ..< mid], depth: depth + 1)), through: last + 1)
                        continue
                    }
                }
            }
            if b == 10 && !options.contains(.preserveWhitespace) {
                let hard = i >= start + 2 && input[i - 1] == 32 && input[i - 2] == 32
                let next = i + 1
                while i > start && input[i - 1] == 32 { i -= 1 }
                emit(hard ? .hardBreak : .softBreak, through: next)
                continue
            }
            if b == 92 && i + 1 < end {
                if input[i + 1] == 10 {
                    emit(.hardBreak, through: i + 2)
                    continue
                }
                let next = input[i + 1]
                if options.contains(.math), next == 40, let close = closing("\\)", after: i + 2), close > i + 2 {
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
            } else if options.contains(.smart) && b == 45 && i + 1 < end && input[i + 1] == 45 {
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
                if let j = index.codeEnd(input, at: i, width: ticks) {
                    var code = input[(i + ticks) ..< j].string.replacingOccurrences(of: "\n", with: " ")
                    if code.first == " " && code.last == " " && code.contains(where: { $0 != " " }) {
                        code = String(code.dropFirst().dropLast())
                    }
                    emit(ticks == 2 && options.contains(.symbols) ? .symbol(code) : .code(code), through: j + ticks)
                } else {
                    i += ticks
                }
                continue
            } else if b == 42 || b == 95 || (b == 126 && options.contains(.strikethrough))
                || ((b == 34 || b == 39) && options.contains(.smart))
            {
                let width = (b == 34 || b == 39) ? 1 : input[i...].prefix { $0 == b }.count
                flush()
                delimiters.process(input, at: i, width: width, options: options)
                i += width
                start = i
                continue
            } else if b == 46 && options.contains(.smart) && input[i...].begins("...") {
                pending += input[start ..< i].string + "…"
                i += 3
                start = i
                continue
            } else if b == 91 || (b == 33 && i + 1 < end && input[i + 1] == 91) {
                let label = i + (b == 33 ? 2 : 1)
                if let j = index.bracket(input, after: label) {
                    let text = input[label ..< j]
                    var next = j + 1
                    var target: MarkdownDestination?
                    if next < end && input[next] == 40, let (destination, k) = input[(next + 1)...].target(inline: true) {
                        target = destination
                        next = k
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
                        if b == 91 && content.contains(where: \.containsLink) {
                            i += 1
                            continue
                        }
                        emit(b == 33 ? .image(target, alt: content) : .link(target, label: content), through: next)
                        continue
                    }
                }
            }
            i += 1
        }
        flush()
        return Delimiters.joined(delimiters.nodes[...])
    }
}

extension Bytes {
    var referenceKey: String {
        string.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }
}
