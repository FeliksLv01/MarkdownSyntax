import Foundation

/// Slices are valid only during a parse. Resolve inlines after collecting definitions,
/// so forward references work without a second block parse.
enum Outline {
    case prose([Bytes], level: Int?)
    case quote([Outline])
    case list(Int?, [(Bool?, [Outline])])
    case table([MarkdownTable.Alignment], Bytes, [Bytes])
    case literal(MarkdownBlock)

    func resolve(_ parser: InlineParser) -> MarkdownBlock {
        switch self {
        case let .literal(block): return block
        case let .quote(children): return .quote(children.map { $0.resolve(parser) })
        case let .list(start, items):
            return .list(
                start: start,
                items: items.map { checked, children in
                    MarkdownListItem(checked: checked, blocks: children.map { $0.resolve(parser) })
                })
        case let .table(alignments, header, rows):
            func row(_ source: Bytes) -> MarkdownTable.Row {
                let cells = BlockReader.cells(source)
                return alignments.indices.map { $0 < cells.count ? parser.parse(cells[$0]) : [] }
            }
            return .table(MarkdownTable(alignments: alignments, header: row(header), rows: rows.map(row)))
        case let .prose(lines, level):
            var result = [MarkdownInline]()
            for (index, line) in lines.enumerated() {
                if index > 0 { result.append(lines[index - 1].ends("  ") ? .hardBreak : .softBreak) }
                result += parser.parse(line.trimmed)
            }
            if let level { return .heading(level: level, content: result) }
            return .paragraph(result)
        }
    }
}

struct BlockReader {
    struct Result {
        let blocks: [MarkdownBlock]
        let boundary: (offset: Int, count: Int)?
        let hasDefinitions: Bool
    }

    private var references: [String: MarkdownDestination] = [:]
    private var boundary: (offset: Int, count: Int)?
    private var pendingMath = false
    private let source: Bytes
    static let depthLimit = 24

    static func read(_ bytes: Bytes) -> Result {
        var reader = BlockReader(source: bytes)
        var lines = bytes.split(separator: 10, omittingEmptySubsequences: false).map {
            $0.last == 13 ? $0.dropLast() : $0
        }
        if bytes.last == 10 { lines.removeLast() }
        let outline = reader.blocks(lines[...], depth: 0)
        let parser = InlineParser(references: reader.references)
        return Result(
            blocks: outline.map { $0.resolve(parser) }, boundary: reader.boundary,
            hasDefinitions: !reader.references.isEmpty)
    }

    private mutating func definition(_ line: Bytes) -> Bool {
        guard line.first == 91, let close = line.firstIndex(of: 93),
            line[close...].begins("]:")
        else { return false }
        let key = line.dropFirst()[..<close].referenceKey
        guard !key.isEmpty, let target = MarkdownDestination(line[(close + 2)...]), !target.url.isEmpty else { return false }
        if references[key] == nil { references[key] = target }
        return true
    }

    mutating func blocks(_ lines: ArraySlice<Bytes>, depth: Int) -> [Outline] {
        var result = [Outline]()
        var paragraph = [Bytes]()
        func flush() {
            if !paragraph.isEmpty {
                result.append(.prose(paragraph, level: nil))
                paragraph = []
            }
        }
        var i = lines.startIndex
        let end = lines.endIndex
        while i < end {
            let line = lines[i]
            let s = line.trimmed
            i += 1
            if s.isEmpty {
                flush()
                // Only completed top-level blank lines can close a stable prefix.
                // A list may still gain items across blank lines.
                if depth == 0, !pendingMath, line.endIndex < source.endIndex {
                    if case .list = result.last { continue }
                    let newline = line.endIndex + (source[line.endIndex] == 13 ? 1 : 0)
                    if newline < source.endIndex && source[newline] == 10 {
                        boundary = (newline + 1, result.count)
                    }
                }
                continue
            }
            if line.begins("    ") && paragraph.isEmpty {
                var code = line.dropFirst(4).string + "\n"
                while i < end && lines[i].begins("    ") {
                    code += lines[i].dropFirst(4).string + "\n"
                    i += 1
                }
                result.append(.literal(.code(language: "", source: code, isClosed: true)))
                continue
            }
            if paragraph.isEmpty && definition(s) { continue }
            if s.begins("```") || s.begins("~~~") {
                flush()
                let fence = s.prefix { $0 == s.first }
                let info = s.dropFirst(fence.count).trimmed.string
                var code = ""
                var closed = false
                while i < end {
                    let next = lines[i]
                    i += 1
                    if next.trimmed.starts(with: fence) && next.trimmed.dropFirst(fence.count).allSatisfy({ $0 == fence.first }) {
                        closed = true
                        break
                    }
                    code += next.string + "\n"
                }
                result.append(.literal(.code(language: info, source: code, isClosed: closed)))
                continue
            }
            if s.begins("$$") || s.begins("\\[") {
                let closer = s.begins("$$") ? "$$" : "\\]"
                var j = i
                var last = s.dropFirst(2)
                while !last.ends(closer) && j < end {
                    let next = lines[j].trimmed
                    if next.begins("```") || next.begins("~~~") || next.begins("\\[")
                        || (next.begins("$$") && next.count > 2)
                    {
                        break
                    }
                    last = next
                    j += 1
                }
                if last.ends(closer) {
                    let raw = lines[(i - 1) ..< j].map(\.string).joined(separator: "\n").trimmingCharacters(in: .whitespaces)
                    let formula = raw.dropFirst(2).dropLast(2).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !formula.isEmpty {
                        flush()
                        result.append(.literal(.math(formula)))
                        i = j
                        continue
                    }
                } else if j == end {
                    pendingMath = true
                }
            }
            if !paragraph.isEmpty, let c = s.first, c == 45 || c == 61, s.allSatisfy({ $0 == c }) {
                result.append(.prose(paragraph, level: c == 61 ? 1 : 2))
                paragraph = []
                continue
            }
            if s.first == 35 {
                let level = s.prefix { $0 == 35 }.count
                var tail = s.dropFirst(level)
                if level <= 6 && (tail.isEmpty || tail.first == 32 || tail.first == 9) {
                    flush()
                    var content = tail
                    while content.last == 35 { content = content.dropLast() }
                    if content.last == 32 || content.last == 9 { tail = content }
                    result.append(.prose([tail.trimmed], level: level))
                    continue
                }
            }
            if s.first == 62 && depth < Self.depthLimit {
                flush()
                var quote = [s.dropFirst().trimmed]
                while i < end && lines[i].trimmed.first == 62 {
                    quote.append(lines[i].trimmed.dropFirst().trimmed)
                    i += 1
                }
                result.append(.quote(blocks(quote[...], depth: depth + 1)))
                continue
            }
            if s.count >= 3, let c = s.first, [45, 42, 95].contains(c), s.allSatisfy({ $0 == c }) {
                flush()
                result.append(.literal(.thematicBreak))
                continue
            }
            if depth < Self.depthLimit, let marker = ListMarker(line) {
                flush()
                i -= 1
                result.append(list(lines, index: &i, marker: marker, depth: depth))
                continue
            }
            if s.contains(124), i < end, let alignment = Self.tableAlignment(lines[i].trimmed),
                Self.cells(s).count == alignment.count
            {
                flush()
                i += 1
                var rows = [Bytes]()
                while i < end && lines[i].contains(124) {
                    rows.append(lines[i].trimmed)
                    i += 1
                }
                result.append(.table(alignment, s, rows))
                continue
            }
            paragraph.append(line)
        }
        flush()
        return result
    }
}
