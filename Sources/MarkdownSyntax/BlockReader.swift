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
        case let .footnote(key, body):
            return .footnoteDefinition(key, body.map { $0.resolve(parser) })
        case let .literal(block):
            return block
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
            let columnCount = alignments.count
            let headerRow = BlockReader.parseRow(header, columnCount: columnCount, parser: parser)
            let bodyRows = rows.map { BlockReader.parseRow($0, columnCount: columnCount, parser: parser) }
            return .table(MarkdownTable(alignments: alignments, header: headerRow, rows: bodyRows))
        case let .prose(lines, level):
            let result: [MarkdownInline]
            if lines.count == 1 {
                result = parser.parse(lines[0].trimmed)
            } else if let rec = parser.recorder {
                var joined = [UInt8]()
                var localMap = [Int]()
                var total = 0
                for line in lines { total += line.count + 1 }
                joined.reserveCapacity(total)
                localMap.reserveCapacity(total + 1)
                for (n, line) in lines.enumerated() {
                    let trimmed = line.trimmed
                    trimmed.append(to: &joined)
                    for idx in trimmed.startIndex ..< trimmed.endIndex {
                        localMap.append(idx)
                    }
                    if n + 1 < lines.count {
                        if line.last == ASCII.space {
                            let trailing = line.countSuffix(ASCII.space)
                            let spaceStart = line.endIndex - trailing
                            for k in 0 ..< trailing {
                                joined.append(ASCII.space)
                                localMap.append(spaceStart + k)
                            }
                        }
                        joined.append(ASCII.lf)
                        localMap.append(line.endIndex)
                    }
                }
                localMap.append(lines.last?.endIndex ?? 0)
                rec.pointee.localMap = localMap
                result = joined.withUnsafeBufferPointer { parser.parse(Bytes($0)) }
                rec.pointee.localMap = nil
            } else {
                // Preserve trailing spaces before a newline for hard breaks.
                // Work in UTF-8 until the inline parser emits actual text nodes.
                var joined = [UInt8]()
                var total = 0
                for line in lines { total += line.count + 1 }
                joined.reserveCapacity(total)
                for (n, line) in lines.enumerated() {
                    line.trimmed.append(to: &joined)
                    if n + 1 < lines.count {
                        if line.last == ASCII.space {
                            let trailing = line.countSuffix(ASCII.space)
                            for _ in 0 ..< trailing { joined.append(ASCII.space) }
                        }
                        joined.append(ASCII.lf)
                    }
                }
                result = joined.withUnsafeBufferPointer { parser.parse(Bytes($0)) }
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
        let sourceMap: MarkdownSourceMap?
    }

    private var definitions: Definitions
    private var boundaryDefinitionCount = 0
    private var boundary: Boundary?
    private var discardable: Boundary?
    private var trackPrefix = false
    private var hasNotes = false
    private var pendingMath = false
    private var normalized = false
    private var ownedBuffers = [OwnedByteBuffer]()
    private let recorder: UnsafeMutablePointer<SourceSpanRecorder>?
    private let source: Bytes
    let options: MarkdownOptions
    var depthLimit: Int { options.contains(.extendedNesting) ? 1024 : 24 }

    static func read(
        _ bytes: Bytes,
        options: MarkdownOptions,
        definitions: Definitions = Definitions(),
        trackPrefix: Bool = false,
        baseOffset: Int = 0
    ) -> Result {
        let trackRanges = options.contains(.sourceRanges)
        if !options.intersection([.inlineOnly, .preserveWhitespace]).isEmpty {
            if options.contains(.preserveWhitespace) {
                if trackRanges {
                    var recorder = SourceSpanRecorder(baseOffset: baseOffset)
                    let inlines = withUnsafeMutablePointer(to: &recorder) { ptr in
                        let parser = InlineParser(references: [:], attributes: [:], options: options, recorder: ptr)
                        return parser.parse(bytes)
                    }
                    recorder.topBlockRanges.append(recorder.mapRange(bytes.startIndex, bytes.endIndex))
                    return Result(blocks: [.paragraph(inlines)], boundary: nil, discardable: nil, definitions: definitions, sourceMap: recorder.finalize())
                }
                let parser = InlineParser(references: [:], attributes: [:], options: options)
                return Result(blocks: [.paragraph(parser.parse(bytes))], boundary: nil, discardable: nil, definitions: definitions, sourceMap: nil)
            }
            if trackRanges {
                let (normalized, originMap) = bytes.normalizedBytesWithMap()
                var recorder = SourceSpanRecorder(offsetMap: originMap, baseOffset: baseOffset)
                let inlines = withUnsafeMutablePointer(to: &recorder) { ptr in
                    let parser = InlineParser(references: [:], attributes: [:], options: options, recorder: ptr)
                    return normalized.withUnsafeBufferPointer { parser.parse(Bytes($0)) }
                }
                recorder.topBlockRanges.append(recorder.mapRange(0, normalized.count))
                return Result(blocks: [.paragraph(inlines)], boundary: nil, discardable: nil, definitions: definitions, sourceMap: recorder.finalize())
            }
            let parser = InlineParser(references: [:], attributes: [:], options: options)
            let normalized = bytes.normalizedBytes()
            let inlines = normalized.withUnsafeBufferPointer { parser.parse(Bytes($0)) }
            return Result(blocks: [.paragraph(inlines)], boundary: nil, discardable: nil, definitions: definitions, sourceMap: nil)
        }

        if !trackRanges {
            var reader = BlockReader(definitions: definitions, recorder: nil, source: bytes, options: options)
            reader.trackPrefix = trackPrefix
            if let lines = reader.scanLinesIfClean() {
                let outline = reader.blocks(lines[...], depth: 0)
                let parser = InlineParser(references: reader.definitions.references, attributes: reader.definitions.attributes, options: options)
                let stable = !reader.hasNotes && reader.boundaryDefinitionCount == reader.definitions.count
                return Result(
                    blocks: outline.map { $0.resolve(parser) },
                    boundary: stable ? reader.boundary : nil,
                    discardable: stable ? reader.discardable : nil,
                    definitions: reader.definitions,
                    sourceMap: nil
                )
            }
            let normalizedBytes = bytes.normalizedBytes()
            return normalizedBytes.withUnsafeBufferPointer { buffer in
                let normalizedSource = Bytes(buffer)
                var normalizedReader = BlockReader(definitions: definitions, recorder: nil, source: normalizedSource, options: options)
                normalizedReader.normalized = true
                let lines = normalizedReader.splitLF(normalizedSource)
                let outline = normalizedReader.blocks(lines[...], depth: 0)
                let parser = InlineParser(
                    references: normalizedReader.definitions.references,
                    attributes: normalizedReader.definitions.attributes,
                    options: options
                )
                return Result(
                    blocks: outline.map { $0.resolve(parser) },
                    boundary: nil,
                    discardable: nil,
                    definitions: normalizedReader.definitions,
                    sourceMap: nil
                )
            }
        }

        return readWithSourceRanges(bytes, options: options, definitions: definitions, trackPrefix: trackPrefix, baseOffset: baseOffset)
    }

    @inline(never)
    private static func readWithSourceRanges(
        _ bytes: Bytes,
        options: MarkdownOptions,
        definitions: Definitions,
        trackPrefix: Bool,
        baseOffset: Int
    ) -> Result {
        var recorder = SourceSpanRecorder(baseOffset: baseOffset)
        let cleanResult: Result? = withUnsafeMutablePointer(to: &recorder) { ptr in
            var reader = BlockReader(definitions: definitions, recorder: ptr, source: bytes, options: options)
            reader.trackPrefix = trackPrefix
            guard let lines = reader.scanLinesIfClean() else { return nil }
            let outline = reader.blocks(lines[...], depth: 0)
            let parser = InlineParser(
                references: reader.definitions.references,
                attributes: reader.definitions.attributes,
                options: options,
                recorder: ptr
            )
            let stable = !reader.hasNotes && reader.boundaryDefinitionCount == reader.definitions.count
            let blocks = outline.map { $0.resolve(parser) }
            return Result(
                blocks: blocks,
                boundary: stable ? reader.boundary : nil,
                discardable: stable ? reader.discardable : nil,
                definitions: reader.definitions,
                sourceMap: ptr.pointee.finalize()
            )
        }
        if let cleanResult { return cleanResult }

        let (normalizedBytes, originMap) = bytes.normalizedBytesWithMap()
        return normalizedBytes.withUnsafeBufferPointer { buffer in
            let normalizedSource = Bytes(buffer)
            var normRecorder = SourceSpanRecorder(offsetMap: originMap, baseOffset: baseOffset)
            return withUnsafeMutablePointer(to: &normRecorder) { ptr in
                var normalizedReader = BlockReader(definitions: definitions, recorder: ptr, source: normalizedSource, options: options)
                normalizedReader.normalized = true
                let lines = normalizedReader.splitLF(normalizedSource)
                let outline = normalizedReader.blocks(lines[...], depth: 0)
                let parser = InlineParser(
                    references: normalizedReader.definitions.references,
                    attributes: normalizedReader.definitions.attributes,
                    options: options,
                    recorder: ptr
                )
                let blocks = outline.map { $0.resolve(parser) }
                return Result(
                    blocks: blocks,
                    boundary: nil,
                    discardable: nil,
                    definitions: normalizedReader.definitions,
                    sourceMap: ptr.pointee.finalize()
                )
            }
        }
    }

    /// Split on LF and verify no NUL/TAB/CR exists in a single pass.
    /// Returns `nil` when normalization is required.
    private func scanLinesIfClean() -> [Bytes]? {
        var lines = [Bytes]()
        if source.count >= 256 {
            lines.reserveCapacity(source.count / 48)
        }
        var start = source.startIndex
        var i = start
        let end = source.endIndex
        let base = source.base
        while i < end {
            while i + 16 <= end {
                let chunk = UnsafeRawPointer(base.advanced(by: i)).loadUnaligned(as: SIMD16<UInt8>.self)
                if chunk.min() > ASCII.cr {
                    i += 16
                } else {
                    break
                }
            }
            while i < end && base[i] > ASCII.cr { i += 1 }
            if i == end { break }
            switch base[i] {
            case ASCII.lf:
                lines.append(Bytes(base: base, start: start, end: i))
                start = i + 1
            case ASCII.nul, ASCII.tab, ASCII.cr:
                return nil
            default:
                break
            }
            i += 1
        }
        if start < end { lines.append(Bytes(base: base, start: start, end: end)) }
        return lines
    }

    private func splitLF(_ input: Bytes) -> [Bytes] {
        var lines = [Bytes]()
        var start = input.startIndex
        var i = start
        let end = input.endIndex
        let base = input.base
        while i < end {
            if base[i] == ASCII.lf {
                lines.append(Bytes(base: base, start: start, end: i))
                start = i + 1
            }
            i += 1
        }
        if start < end {
            lines.append(Bytes(base: base, start: start, end: end))
        }
        return lines
    }

    private mutating func definition(_ lines: ArraySlice<Bytes>, index i: inout Int) -> Bool {
        let first = lines[i - 1].trimmed
        guard first.first == ASCII.lbracket else { return false }
        var data = [UInt8]()
        first.append(to: &data)
        var j = i
        while !data.contains(ASCII.rbracket) && data.count < 1000 && j < lines.endIndex && !lines[j].isBlank {
            data.append(ASCII.lf)
            lines[j].trimmed.append(to: &data)
            j += 1
        }
        var k = 1
        while k < data.count && data[k] != ASCII.rbracket {
            if data[k] == ASCII.lbracket { return false }
            k += data[k] == ASCII.backslash ? 2 : 1
        }
        guard k <= 1000, k + 1 < data.count, data[k + 1] == ASCII.colon else { return false }
        let key = data.withUnsafeBufferPointer { Bytes($0, start: 1, end: k).referenceKey }
        guard !key.isEmpty else { return false }

        var dest = [UInt8]()
        data.withUnsafeBufferPointer { Bytes($0, start: k + 2, end: data.count).trimmed.append(to: &dest) }
        if dest.isEmpty && j < lines.endIndex {
            lines[j].trimmed.append(to: &dest)
            j += 1
        }
        var valid = dest.withUnsafeBufferPointer { Bytes($0).target(inline: false)?.0 }
        var consumed = j
        if valid?.title == nil {
            while j < lines.endIndex && !lines[j].isBlank {
                let trimmedNext = lines[j].trimmed
                if valid != nil, let firstByte = trimmedNext.first,
                    firstByte != ASCII.quote && firstByte != ASCII.apos && firstByte != ASCII.lparen
                {
                    break
                }
                if valid == nil && !dest.contains(ASCII.quote) && !dest.contains(ASCII.apos) && !dest.contains(ASCII.lparen) {
                    break
                }
                dest.append(ASCII.lf)
                trimmedNext.append(to: &dest)
                j += 1
                if let next = dest.withUnsafeBufferPointer({ Bytes($0).target(inline: false)?.0 }) {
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
        guard !line.hasFourSpaces else { return false }
        let s = line.trimmed
        guard let c = s.first, c == ASCII.star || c == ASCII.minus || c == ASCII.underscore else { return false }
        var count = 0
        var idx = s.startIndex
        let end = s.endIndex
        while idx < end {
            let b = s[idx]
            if b == c {
                count += 1
            } else if b != ASCII.space && b != ASCII.tab {
                return false
            }
            idx += 1
        }
        return count >= 3
    }

    static func interrupts(_ line: Bytes) -> Bool {
        if line.hasFourSpaces { return false }
        let s = line.trimmed
        guard let first = s.first else { return true }
        if first == ASCII.gt || first == ASCII.hash || rule(line)
            || s.begins(ASCII.backtick, ASCII.backtick, ASCII.backtick)
            || s.begins(ASCII.tilde, ASCII.tilde, ASCII.tilde)
            || s.begins(ASCII.dollar, ASCII.dollar)
        {
            return true
        }
        if let m = ListMarker(line), m.start == nil || m.start == 1 { return true }
        return first == ASCII.lt && HTML.terminator(s, interrupt: true) != nil
    }

    mutating func blocks(_ lines: ArraySlice<Bytes>, depth: Int) -> [Outline] {
        var result = [Outline]()
        var paragraph = [Bytes]()
        let rec = recorder
        let sourceBase = source.base
        let isTopLevel = depth == 0
        @inline(__always)
        func recordBlock(_ kind: MarkdownSpan.Kind, startLine: Bytes, endLine: Bytes) {
            rec?.pointee.recordBlock(kind, startLine: startLine, endLine: endLine, sourceBase: sourceBase, isTopLevel: isTopLevel)
        }
        func flush() {
            if !paragraph.isEmpty {
                if let rec {
                    rec.pointee.recordBlock(.paragraph, startLine: paragraph[0], endLine: paragraph[paragraph.count - 1], sourceBase: sourceBase, isTopLevel: isTopLevel)
                }
                result.append(.prose(paragraph, level: nil))
                paragraph.removeAll(keepingCapacity: true)
            }
        }
        let trackRanges = rec != nil
        var i = lines.startIndex
        let end = lines.endIndex
        while i < end {
            let blockStartIdx = i
            let line = lines[i]
            let s = line.trimmed
            i += 1
            if s.isEmpty {
                flush()
                recordBoundaryIfStable(line: line, depth: depth, result: result)
                continue
            }
            if line.hasFourSpaces {
                if !paragraph.isEmpty {
                    paragraph.append(line)
                } else {
                    let (block, endIdx) = readIndentedCode(firstLine: line, startIdx: blockStartIdx, lines: lines, index: &i)
                    if trackRanges { recordBlock(.codeBlock, startLine: lines[blockStartIdx], endLine: lines[endIdx]) }
                    result.append(block)
                }
                continue
            }
            let first = s[s.startIndex]
            if first == ASCII.lt, let terminator = HTML.terminator(s, interrupt: !paragraph.isEmpty) {
                flush()
                let block = readHTMLBlock(firstLine: line, terminator: terminator, lines: lines, index: &i)
                if trackRanges { recordBlock(.htmlBlock, startLine: lines[blockStartIdx], endLine: lines[i - 1]) }
                result.append(block)
                continue
            }
            if first == ASCII.caret, options.contains(.attributes), paragraph.isEmpty, s.begins(ASCII.caret, ASCII.lbracket),
                let close = s.firstIndex(of: ASCII.rbracket), close > s.startIndex + 2, s[close...].begins(ASCII.rbracket, ASCII.colon)
            {
                let key = s[(s.startIndex + 2) ..< close].referenceKey
                if definitions.attributes[key] == nil { definitions.attributes[key] = s[(close + 2)...].trimmed.string }
                continue
            }
            if first == ASCII.lbracket, options.contains(.footnotes), depth < depthLimit, s.begins(ASCII.lbracket, ASCII.caret),
                let close = s.firstIndex(of: ASCII.rbracket), close > s.startIndex + 2, s[close...].begins(ASCII.rbracket, ASCII.colon)
            {
                flush()
                let block = readFootnote(trimmedLine: s, close: close, lines: lines, index: &i, depth: depth)
                if trackRanges { recordBlock(.footnoteDefinition, startLine: lines[blockStartIdx], endLine: lines[i - 1]) }
                result.append(block)
                continue
            }
            if first == ASCII.lbracket, paragraph.isEmpty, definition(lines, index: &i) {
                continue
            }
            if (first == ASCII.backtick && s.begins(ASCII.backtick, ASCII.backtick, ASCII.backtick) && !s.dropFirst(s.countPrefix(ASCII.backtick)).contains(ASCII.backtick))
                || (first == ASCII.tilde && s.begins(ASCII.tilde, ASCII.tilde, ASCII.tilde))
            {
                flush()
                let block = readFencedCode(line: line, trimmed: s, lines: lines, index: &i)
                if trackRanges { recordBlock(.codeBlock, startLine: lines[blockStartIdx], endLine: lines[i - 1]) }
                result.append(block)
                continue
            }
            if options.contains(.math),
                (first == ASCII.dollar && s.begins(ASCII.dollar, ASCII.dollar))
                    || (first == ASCII.backslash && s.begins(ASCII.backslash, ASCII.lbracket))
            {
                if let math = readMathBlock(trimmed: s, lines: lines, index: &i) {
                    flush()
                    if trackRanges { recordBlock(.mathBlock, startLine: lines[blockStartIdx], endLine: lines[i - 1]) }
                    result.append(math)
                    continue
                }
            }
            if !paragraph.isEmpty, first == ASCII.minus || first == ASCII.eq, s.countPrefix(first) == s.count {
                let level = first == ASCII.eq ? 1 : 2
                if trackRanges { recordBlock(.heading(level: level), startLine: paragraph[0], endLine: line) }
                result.append(.prose(paragraph, level: level))
                paragraph.removeAll(keepingCapacity: true)
                continue
            }
            if first == ASCII.hash {
                let level = s.countPrefix(ASCII.hash)
                var tail = s.dropFirst(level)
                if level <= 6 && (tail.isEmpty || tail.first == ASCII.space || tail.first == ASCII.tab) {
                    flush()
                    let trailingHashes = tail.countSuffix(ASCII.hash)
                    let content = tail.dropLast(trailingHashes)
                    if content.last == ASCII.space || content.last == ASCII.tab { tail = content }
                    if trackRanges { recordBlock(.heading(level: level), startLine: line, endLine: line) }
                    result.append(.prose([tail.trimmed], level: level))
                    continue
                }
            }
            if first == ASCII.gt && depth < depthLimit {
                flush()
                let block = readBlockQuote(firstLine: line, lines: lines, index: &i, depth: depth)
                if trackRanges { recordBlock(.quote, startLine: lines[blockStartIdx], endLine: lines[i - 1]) }
                result.append(block)
                continue
            }
            if Self.rule(line) {
                flush()
                if trackRanges { recordBlock(.thematicBreak, startLine: line, endLine: line) }
                result.append(.literal(.thematicBreak))
                continue
            }
            if depth < depthLimit, let marker = ListMarker(line), paragraph.isEmpty || ((marker.start ?? 1) == 1 && line.count > marker.contentOffset) {
                flush()
                i -= 1
                let block = list(lines, index: &i, marker: marker, depth: depth)
                if trackRanges { recordBlock(.list, startLine: lines[blockStartIdx], endLine: lines[i - 1]) }
                result.append(block)
                continue
            }
            if options.contains(.tables), s.count > 1, i < end,
                s.contains(ASCII.pipe) || lines[i].contains(ASCII.vt) || lines[i].contains(ASCII.ff),
                let alignment = Self.tableAlignment(lines[i].trimmed),
                Self.cellCount(s) == alignment.count
            {
                flush()
                let block = readTable(header: s, alignment: alignment, lines: lines, index: &i)
                if trackRanges { recordBlock(.table, startLine: lines[blockStartIdx], endLine: lines[i - 1]) }
                result.append(block)
                continue
            }
            paragraph.append(line)
        }
        flush()
        return result
    }

    // MARK: - Block helpers

    private mutating func recordBoundaryIfStable(line: Bytes, depth: Int, result: [Outline]) {
        // Only completed top-level blank lines can close a stable prefix.
        // A list may still gain items across blank lines.
        guard depth == 0, !pendingMath, line.endIndex < source.endIndex, !normalized else { return }
        if case .list = result.last { return }
        let next = Boundary(offset: line.endIndex + 1, count: result.count)
        // A later definition can only affect a block containing '['.
        // Retain from the preceding safe boundary, even if a single
        // chunk includes both the stable prefix and the first link.
        if trackPrefix {
            let start = boundary?.offset ?? source.startIndex
            if source[start ..< next.offset].contains(ASCII.lbracket) {
                trackPrefix = false
            } else {
                discardable = next
            }
        }
        boundary = next
        boundaryDefinitionCount = definitions.count
    }

    private func readIndentedCode(firstLine: Bytes, startIdx: Int, lines: ArraySlice<Bytes>, index i: inout Int) -> (Outline, Int) {
        var code = [UInt8]()
        var gap = [UInt8]()
        firstLine.dropFirst(4).append(to: &code)
        code.append(ASCII.lf)
        var lastCodeIdx = startIdx
        let end = lines.endIndex
        while i < end {
            let next = lines[i]
            if next.isBlank {
                next.dropFirst(4).append(to: &gap)
                gap.append(ASCII.lf)
            } else if next.hasFourSpaces {
                if !gap.isEmpty {
                    code.append(contentsOf: gap)
                    gap.removeAll(keepingCapacity: true)
                }
                next.dropFirst(4).append(to: &code)
                code.append(ASCII.lf)
                lastCodeIdx = i
            } else {
                break
            }
            i += 1
        }
        return (.literal(.code(language: "", source: String(decoding: code, as: UTF8.self), isClosed: true)), lastCodeIdx)
    }

    private func readHTMLBlock(firstLine: Bytes, terminator: HTMLBlockEnd, lines: ArraySlice<Bytes>, index i: inout Int) -> Outline {
        var html = [UInt8]()
        firstLine.append(to: &html)
        html.append(ASCII.lf)
        let end = lines.endIndex
        while i < end {
            switch terminator {
            case .literal(let term):
                if Self.containsCaseInsensitive(lines[i - 1], term) { return .literal(.html(String(decoding: html, as: UTF8.self))) }
            case .blankLine:
                if lines[i].isBlank { return .literal(.html(String(decoding: html, as: UTF8.self))) }
            }
            lines[i].append(to: &html)
            html.append(ASCII.lf)
            i += 1
        }
        return .literal(.html(String(decoding: html, as: UTF8.self)))
    }

    private static func containsCaseInsensitive(_ haystack: Bytes, _ needle: StaticString) -> Bool {
        let nLen = needle.utf8CodeUnitCount
        guard haystack.count >= nLen else { return false }
        let nPtr = needle.utf8Start
        let hBase = haystack.base
        let limit = haystack.endIndex - nLen
        var i = haystack.startIndex
        while i <= limit {
            var matched = true
            for k in 0 ..< nLen {
                var hb = hBase[i + k]
                if hb >= 65 && hb <= 90 { hb |= 32 }
                if hb != nPtr[k] {
                    matched = false
                    break
                }
            }
            if matched { return true }
            i += 1
        }
        return false
    }

    private mutating func readFootnote(trimmedLine s: Bytes, close: Int, lines: ArraySlice<Bytes>, index i: inout Int, depth: Int) -> Outline {
        hasNotes = true
        let key = s[(s.startIndex + 2) ..< close].string
        var body = [s[(close + 2)...].trimmed]
        let end = lines.endIndex
        while i < end && (lines[i].isBlank || lines[i].hasFourSpaces) {
            body.append(lines[i].dropFirst(4))
            i += 1
        }
        return .footnote(key, blocks(body[...], depth: depth + 1))
    }

    private func readFencedCode(line: Bytes, trimmed s: Bytes, lines: ArraySlice<Bytes>, index i: inout Int) -> Outline {
        let fenceByte = s[s.startIndex]
        let fenceCount = s.countPrefix(fenceByte)
        let info = s.dropFirst(fenceCount).trimmed.unescaped
        let openingIndent = line.countPrefix(ASCII.space)
        var code = [UInt8]()
        var closed = false
        let end = lines.endIndex
        while i < end {
            let next = lines[i]
            i += 1
            if !next.hasFourSpaces {
                let nt = next.trimmed
                if nt.count >= fenceCount && nt.countPrefix(fenceByte) == nt.count {
                    closed = true
                    break
                }
            }
            let strip = min(openingIndent, next.countPrefix(ASCII.space))
            next.dropFirst(strip).append(to: &code)
            code.append(ASCII.lf)
        }
        return .literal(.code(language: info, source: String(decoding: code, as: UTF8.self), isClosed: closed))
    }

    private mutating func readMathBlock(trimmed s: Bytes, lines: ArraySlice<Bytes>, index i: inout Int) -> Outline? {
        let isDollar = s.first == ASCII.dollar
        let end = lines.endIndex
        var j = i
        var last = s.dropFirst(2)
        func hasCloser(_ slice: Bytes) -> Bool {
            isDollar ? slice.ends(ASCII.dollar, ASCII.dollar) : slice.ends(ASCII.backslash, ASCII.rbracket)
        }
        while !hasCloser(last) && j < end {
            let next = lines[j].trimmed
            if next.begins(ASCII.backtick, ASCII.backtick, ASCII.backtick)
                || next.begins(ASCII.tilde, ASCII.tilde, ASCII.tilde)
                || next.begins(ASCII.backslash, ASCII.lbracket)
                || (next.begins(ASCII.dollar, ASCII.dollar) && next.count > 2)
            {
                break
            }
            last = next
            j += 1
        }
        if hasCloser(last) {
            var raw = [UInt8]()
            for k in (i - 1) ..< j {
                if k > i - 1 { raw.append(ASCII.lf) }
                lines[k].append(to: &raw)
            }
            // Trim horizontal whitespace around delimiters, strip opening/closing 2-byte markers,
            // then trim surrounding whitespace and newlines from the formula body.
            var start = 0
            var stop = raw.count
            while start < stop && (raw[start] == ASCII.space || raw[start] == ASCII.tab) { start += 1 }
            while stop > start && (raw[stop - 1] == ASCII.space || raw[stop - 1] == ASCII.tab) { stop -= 1 }
            start += 2
            stop -= 2
            while start < stop && (raw[start] == ASCII.space || raw[start] == ASCII.tab || raw[start] == ASCII.lf || raw[start] == ASCII.cr) {
                start += 1
            }
            while stop > start && (raw[stop - 1] == ASCII.space || raw[stop - 1] == ASCII.tab || raw[stop - 1] == ASCII.lf || raw[stop - 1] == ASCII.cr) {
                stop -= 1
            }
            if start < stop {
                let formula = raw.withUnsafeBufferPointer { Bytes($0, start: start, end: stop).string }
                i = j
                return .literal(.math(formula))
            }
        } else if j == end {
            pendingMath = true
        }
        return nil
    }

    private mutating func readBlockQuote(firstLine: Bytes, lines: ArraySlice<Bytes>, index i: inout Int, depth: Int) -> Outline {
        func unquote(_ line: Bytes) -> Bytes {
            let tail = line.dropFirst(line.countPrefix(ASCII.space) + 1)
            return tail.first == ASCII.space ? tail.dropFirst() : tail
        }
        var quote = [unquote(firstLine)]
        let end = lines.endIndex
        while i < end {
            let next = lines[i]
            let nextTrimmed = next.trimmed
            if nextTrimmed.first == ASCII.gt && !next.hasFourSpaces {
                quote.append(unquote(next))
            } else if !Self.interrupts(next), let prior = quote.last, !prior.isBlank,
                !prior.hasFourSpaces,
                !prior.trimmed.begins(ASCII.backtick, ASCII.backtick, ASCII.backtick),
                !prior.trimmed.begins(ASCII.tilde, ASCII.tilde, ASCII.tilde),
                !Self.rule(prior), prior.trimmed.first != ASCII.hash
            {
                // Prefix lazy continuation lines starting with `=` with 4 spaces so the nested
                // block parse does not misinterpret them as a Setext H1 underline.
                if nextTrimmed.first == ASCII.eq {
                    let owned = OwnedByteBuffer(prefix: [ASCII.space, ASCII.space, ASCII.space, ASCII.space], copying: next)
                    ownedBuffers.append(owned)
                    quote.append(owned.bytes)
                } else {
                    quote.append(next)
                }
            } else {
                break
            }
            i += 1
        }
        var count = 1
        if quote.count == 1 {
            while quote[0].first == ASCII.gt && (options.contains(.extendedNesting) || count + depth < depthLimit) {
                quote[0] = unquote(quote[0])
                count += 1
            }
        }
        return .quote(count, blocks(quote[...], depth: depth + count))
    }

    private func readTable(header: Bytes, alignment: [MarkdownTable.Alignment], lines: ArraySlice<Bytes>, index i: inout Int) -> Outline {
        i += 1
        var rows = [Bytes]()
        let end = lines.endIndex
        while i < end && !lines[i].isBlank && !Self.interrupts(lines[i]) {
            rows.append(lines[i].trimmed)
            i += 1
        }
        return .table(alignment, header, rows)
    }
}
