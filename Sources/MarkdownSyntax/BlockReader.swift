import Foundation

/// Slices are valid only during a parse. Resolve inlines after collecting definitions,
/// so forward references work without a second block parse.
enum Outline {
    case prose([Bytes], level: Int?)
    case quote(Int, [Outline])
    case list(Int?, Bool, [(Bool?, [Outline])])
    case table([MarkdownTable.Alignment], Bytes, [Bytes])
    case footnote(String, [Outline])
    case literal(MarkdownBlock)

    func resolve(_ parser: InlineParser) -> MarkdownBlock {
        switch self {
        case let .footnote(key, body): return .footnoteDefinition(key, body.map { $0.resolve(parser) })
        case let .literal(block): return block
        case let .quote(count, children):
            var block = MarkdownBlock.quote(children.map { $0.resolve(parser) })
            for _ in 1 ..< count { block = .quote([block]) }
            return block
        case let .list(start, loose, items):
            return .list(
                start: start,
                items: items.map { checked, children in
                    MarkdownListItem(checked: checked, loose: loose, blocks: children.map { $0.resolve(parser) })
                })
        case let .table(alignments, header, rows):
            func row(_ source: Bytes) -> MarkdownTable.Row {
                let cells = BlockReader.cells(source)
                return alignments.indices.map { $0 < cells.count ? parser.parse(cells[$0]) : [] }
            }
            return .table(MarkdownTable(alignments: alignments, header: row(header), rows: rows.map(row)))
        case let .prose(lines, level):
            let result: [MarkdownInline]
            if lines.count == 1 {
                result = parser.parse(lines[0].trimmed)
            } else {
                // Preserve trailing spaces before a newline for hard breaks.
                // Work in UTF-8 until the inline parser emits actual text nodes.
                var joined = [UInt8]()
                joined.reserveCapacity(lines.reduce(0) { $0 + $1.count + 1 })
                for (n, line) in lines.enumerated() {
                    joined.append(contentsOf: line.trimmed)
                    if n + 1 < lines.count {
                        if line.last == 32 {
                            let count = line.reversed().prefix { $0 == 32 }.count
                            joined.append(contentsOf: repeatElement(32, count: count))
                        }
                        joined.append(10)
                    }
                }
                result = parser.parse(joined[...])
            }
            if let level { return .heading(level: level, content: result) }
            return .paragraph(result)
        }
    }
}

struct BlockReader {
    struct Definitions: Sendable {
        var references: [String: MarkdownDestination] = [:]
        var attributes: [String: String] = [:]
        var count: Int { references.count + attributes.count }
    }

    struct Boundary {
        let offset: Int
        let count: Int
    }

    struct Result {
        let blocks: [MarkdownBlock]
        let boundary: Boundary?
        let discardable: Boundary?
        let definitions: Definitions
    }

    private var definitions: Definitions
    private var boundaryDefinitionCount = 0
    private var boundary: Boundary?
    private var discardable: Boundary?
    private var trackPrefix = false
    private var hasNotes = false
    private var pendingMath = false
    private var normalized = false
    private let source: Bytes
    let options: MarkdownOptions
    var depthLimit: Int { options.contains(.extendedNesting) ? 1024 : 24 }

    static func read(_ bytes: Bytes, options: MarkdownOptions, definitions: Definitions = Definitions(), trackPrefix: Bool = false) -> Result {
        var reader = BlockReader(definitions: definitions, source: bytes, options: options)
        if !options.intersection([.inlineOnly, .preserveWhitespace]).isEmpty {
            let parser = InlineParser(references: [:], attributes: [:], options: options)
            let source = options.contains(.preserveWhitespace) ? bytes : bytes.normalized
            return Result(blocks: [.paragraph(parser.parse(source))], boundary: nil, discardable: nil, definitions: definitions)
        }
        reader.trackPrefix = trackPrefix
        let lines = reader.sourceLines()
        let outline = reader.blocks(lines[...], depth: 0)
        let parser = InlineParser(references: reader.definitions.references, attributes: reader.definitions.attributes, options: options)
        // Never cache a partial definition. Its destination or title may still
        // change as the next chunk arrives, or the whole definition can disappear.
        let stable = !reader.normalized && !reader.hasNotes && reader.boundaryDefinitionCount == reader.definitions.count
        return Result(
            blocks: outline.map { $0.resolve(parser) }, boundary: stable ? reader.boundary : nil,
            discardable: stable ? reader.discardable : nil, definitions: reader.definitions)
    }

    /// Split and check for normalization in the same pass. Keep the original
    /// indices for streaming updates unless normalization changes the bytes.
    private mutating func sourceLines() -> [Bytes] {
        var lines = [Bytes]()
        var start = source.startIndex
        var i = start
        let end = source.endIndex
        while i < end {
            while i < end && source[i] > 13 { i += 1 }
            if i == end { break }
            switch source[i] {
            case 10:
                lines.append(source[start ..< i])
                start = i + 1
            case 0, 9, 13:
                normalized = true
                let input = source.normalized
                lines = input.split(separator: 10, omittingEmptySubsequences: false)
                if input.last == 10 { lines.removeLast() }
                return lines
            default: break
            }
            i += 1
        }
        if start < end { lines.append(source[start ..< end]) }
        return lines
    }

    private mutating func definition(_ lines: ArraySlice<Bytes>, index i: inout Int) -> Bool {
        let first = lines[i - 1].trimmed
        guard first.first == 91 else { return false }
        var data = Array(first)
        var j = i
        while !data.contains(93) && data.count < 1000 && j < lines.endIndex && !lines[j].trimmed.isEmpty {
            data += [10] + lines[j].trimmed
            j += 1
        }
        var k = 1
        while k < data.count && data[k] != 93 {
            if data[k] == 91 { return false }
            k += data[k] == 92 ? 2 : 1
        }
        guard k <= 1000, k + 1 < data.count, data[k + 1] == 58 else { return false }
        let key = data[1 ..< k].referenceKey
        guard !key.isEmpty else { return false }
        var dest = Array(data[(k + 2)...].trimmed)
        if dest.isEmpty && j < lines.endIndex {
            dest = Array(lines[j].trimmed)
            j += 1
        }
        var valid = dest[...].target(inline: false)?.0
        var consumed = j
        if valid?.title == nil {
            while j < lines.endIndex && !lines[j].trimmed.isEmpty {
                if valid != nil && ![34, 39, 40].contains(lines[j].trimmed.first!) { break }
                if valid == nil && !dest.contains(34) && !dest.contains(39) && !dest.contains(40) { break }
                dest += [10] + lines[j].trimmed
                j += 1
                if let next = dest[...].target(inline: false)?.0 {
                    valid = next
                    consumed = j
                    break
                }
            }
        }
        guard let target = valid else { return false }
        if definitions.references[key] == nil { definitions.references[key] = target }
        i = consumed
        return true
    }

    static func rule(_ line: Bytes) -> Bool {
        let s = line.trimmed
        guard !line.begins("    "), let c = s.first, [42, 45, 95].contains(c) else { return false }
        var count = 0
        for b in s {
            if b == c { count += 1 } else if b != 32 && b != 9 { return false }
        }
        return count >= 3
    }
    static func interrupts(_ line: Bytes) -> Bool {
        let s = line.trimmed
        if s.isEmpty { return true }
        if line.begins("    ") { return false }
        if s.first == 62 || s.first == 35 || rule(line) || s.begins("```") || s.begins("~~~") || s.begins("$$") { return true }
        if let m = ListMarker(line), m.start == nil || m.start == 1 { return true }
        return s.first == 60 && HTML.terminator(s, interrupt: true) != nil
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
                if depth == 0, !pendingMath, line.endIndex < source.endIndex, !normalized {
                    if case .list = result.last { continue }
                    let next = Boundary(offset: line.endIndex + 1, count: result.count)
                    // A later definition can only affect a block containing '['.
                    // Retain from the preceding safe boundary, even if a single
                    // chunk includes both the stable prefix and the first link.
                    if trackPrefix {
                        let start = boundary?.offset ?? source.startIndex
                        if source[start ..< next.offset].contains(91) {
                            trackPrefix = false
                        } else {
                            discardable = next
                        }
                    }
                    boundary = next
                    boundaryDefinitionCount = definitions.count
                }
                continue
            }
            if line.begins("    ") && !paragraph.isEmpty {
                paragraph.append(line)
                continue
            }
            if line.begins("    ") && paragraph.isEmpty {
                var code = line.dropFirst(4).string + "\n"
                var gap = ""
                while i < end {
                    if lines[i].trimmed.isEmpty {
                        gap += lines[i].dropFirst(4).string + "\n"
                    } else if lines[i].begins("    ") {
                        code += gap + lines[i].dropFirst(4).string + "\n"
                        gap = ""
                    } else {
                        break
                    }
                    i += 1
                }
                result.append(.literal(.code(language: "", source: code, isClosed: true)))
                continue
            }
            if s.first == 60, let terminator = HTML.terminator(s, interrupt: !paragraph.isEmpty) {
                flush()
                var html = line.string + "\n"
                while i < end {
                    if terminator.isEmpty {
                        if lines[i].trimmed.isEmpty { break }
                    } else if lines[i - 1].string.lowercased().contains(terminator) {
                        break
                    }
                    html += lines[i].string + "\n"
                    i += 1
                }
                result.append(.literal(.html(html)))
                continue
            }
            if options.contains(.attributes), paragraph.isEmpty, s.begins("^["),
                let close = s.firstIndex(of: 93), close > s.startIndex + 2, s[close...].begins("]:")
            {
                let key = s[(s.startIndex + 2) ..< close].referenceKey
                if definitions.attributes[key] == nil { definitions.attributes[key] = s[(close + 2)...].trimmed.string }
                continue
            }
            if options.contains(.footnotes), depth < depthLimit, s.begins("[^"),
                let close = s.firstIndex(of: 93), close > s.startIndex + 2, s[close...].begins("]:")
            {
                flush()
                hasNotes = true
                let key = s[(s.startIndex + 2) ..< close].string
                var body = [s[(close + 2)...].trimmed]
                while i < end && (lines[i].trimmed.isEmpty || lines[i].begins("    ")) {
                    body.append(lines[i].dropFirst(4))
                    i += 1
                }
                result.append(.footnote(key, blocks(body[...], depth: depth + 1)))
                continue
            }
            if paragraph.isEmpty && definition(lines, index: &i) { continue }
            if (s.begins("```") && !s.drop(while: { $0 == 96 }).contains(96)) || s.begins("~~~") {
                flush()
                let fence = s.prefix { $0 == s.first }
                let info = s.dropFirst(fence.count).trimmed.unescaped
                var code = ""
                var closed = false
                while i < end {
                    let next = lines[i]
                    i += 1
                    if !next.begins("    ") && next.trimmed.starts(with: fence) && next.trimmed.dropFirst(fence.count).allSatisfy({ $0 == fence.first }) {
                        closed = true
                        break
                    }
                    code += next.dropFirst(min(line.prefix { $0 == 32 }.count, next.prefix { $0 == 32 }.count)).string + "\n"
                }
                result.append(.literal(.code(language: info, source: code, isClosed: closed)))
                continue
            }
            if options.contains(.math), s.begins("$$") || s.begins("\\[") {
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
            if s.first == 62 && depth < depthLimit {
                flush()
                func unquote(_ s: Bytes) -> Bytes {
                    let tail = s.drop(while: { $0 == 32 }).dropFirst()
                    return tail.first == 32 ? tail.dropFirst() : tail
                }
                var quote = [unquote(line)]
                while i < end {
                    if lines[i].trimmed.first == 62 && !lines[i].begins("    ") {
                        quote.append(unquote(lines[i]))
                    } else if !Self.interrupts(lines[i]), let prior = quote.last, !prior.trimmed.isEmpty,
                        !prior.begins("    "), !prior.trimmed.begins("```"), !prior.trimmed.begins("~~~"), !Self.rule(prior), prior.trimmed.first != 35
                    {
                        quote.append(lines[i].trimmed.first == 61 ? Array(("    " + lines[i].string).utf8)[...] : lines[i])
                    } else {
                        break
                    }
                    i += 1
                }
                var count = 1
                if quote.count == 1 {
                    while quote[0].first == 62 && (options.contains(.extendedNesting) || count + depth < depthLimit) {
                        quote[0] = unquote(quote[0])
                        count += 1
                    }
                }
                result.append(.quote(count, blocks(quote[...], depth: depth + count)))
                continue
            }
            if Self.rule(line) {
                flush()
                result.append(.literal(.thematicBreak))
                continue
            }
            if depth < depthLimit, let marker = ListMarker(line), paragraph.isEmpty || ((marker.start ?? 1) == 1 && line.count > marker.contentOffset) {
                flush()
                i -= 1
                result.append(list(lines, index: &i, marker: marker, depth: depth))
                continue
            }
            if options.contains(.tables), s.count > 1, i < end, s.contains(124) || lines[i].contains(11) || lines[i].contains(12), let alignment = Self.tableAlignment(lines[i].trimmed),
                Self.cells(s).count == alignment.count
            {
                flush()
                i += 1
                var rows = [Bytes]()
                while i < end && !lines[i].trimmed.isEmpty && (lines[i].contains(124) || !Self.interrupts(lines[i])) {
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
