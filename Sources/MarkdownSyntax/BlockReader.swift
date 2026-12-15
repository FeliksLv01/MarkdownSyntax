/// Slices are valid only during a parse. Resolve inlines after collecting definitions,
/// so forward references work without a second block parse.
enum Outline {
    case prose(Bytes, level: Int?)
    case multiline([Bytes], level: Int?)
    case quote(Int, [Outline])
    case list(Int?, Bool, [(Bool?, [Outline])])
    case table([MarkdownTable.Alignment], Bytes, [Bytes])
    case footnote(String, [Outline])
    case literal(MarkdownBlock)

    fileprivate func resolve(_ parser: InlineParser, tabs: inout TabCursor) -> MarkdownBlock {
        switch self {
        case let .footnote(key, body):
            return .footnoteDefinition(key, body.map { $0.resolve(parser, tabs: &tabs) })
        case let .literal(block):
            return block
        case let .quote(count, children):
            var block = MarkdownBlock.quote(children.map { $0.resolve(parser, tabs: &tabs) })
            for _ in 1 ..< count { block = .quote([block]) }
            return block
        case let .list(start, loose, items):
            return .list(
                start: start,
                items: items.map { checked, children in
                    MarkdownListItem(checked: checked, loose: loose, blocks: children.map { $0.resolve(parser, tabs: &tabs) })
                })
        case let .table(alignments, header, rows):
            let columnCount = alignments.count
            let headerRow = BlockReader.parseRow(header, columnCount: columnCount, parser: parser)
            let bodyRows = rows.map { BlockReader.parseRow($0, columnCount: columnCount, parser: parser) }
            return .table(MarkdownTable(alignments: alignments, header: headerRow, rows: bodyRows))
        case let .prose(text, level):
            let result = parser.parse(text)
            if let level { return .heading(level: level, content: result) }
            return .paragraph(result)
        case let .multiline(lines, level):
            // Preserve trailing spaces before a newline for hard breaks.
            var joined = [UInt8]()
            var localMap: [Int]? = parser.recorder == nil ? nil : []
            var total = 0
            for line in lines { total += line.count + 1 }
            joined.reserveCapacity(total)
            localMap?.reserveCapacity(total + 1)
            for (n, line) in lines.enumerated() {
                tabs.append(line.trimmed, to: &joined, map: &localMap)
                if n + 1 < lines.count {
                    if line.last == ASCII.space {
                        let trailing = line.countSuffix(ASCII.space)
                        for _ in 0 ..< trailing { joined.append(ASCII.space) }
                        localMap?.append(contentsOf: (line.endIndex - trailing) ..< line.endIndex)
                    }
                    joined.append(ASCII.lf)
                    localMap?.append(line.endIndex)
                }
            }
            localMap?.append(lines.last?.endIndex ?? 0)
            parser.recorder?.pointee.localMap = localMap
            let result = joined.withUnsafeBufferPointer { parser.parse(Bytes($0)) }
            parser.recorder?.pointee.localMap = nil
            if let level { return .heading(level: level, content: result) }
            return .paragraph(result)
        }
    }

    // Plain LF-separated lines already have the exact bytes and offsets
    // the inline parser needs. Indentation, CRLF and stripped markers need joining.
    fileprivate static func contiguousProse(_ lines: [Bytes]) -> Bytes? {
        let first = lines[0]
        var start = first.startIndex
        for line in lines {
            guard line.startIndex == start, line.first != ASCII.space, line.first != ASCII.tab,
                line.last != ASCII.space, line.last != ASCII.tab
            else { return nil }
            if start != first.startIndex && line.base[start - 1] != ASCII.lf { return nil }
            start = line.endIndex + 1
        }
        return Bytes(base: first.base, start: first.startIndex, end: start - 1)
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
    private var needsBoundary = false
    private var trackPrefix = false
    private var hasNotes = false
    private var pendingMath = false
    private var expandedTabs = TabCursor(ranges: [])
    private var continuationCache: ContinuationCache?
    private var probing = false
    var openParagraph: Continuation?
    private var recorder: UnsafeMutablePointer<SourceSpanRecorder>?
    private let source: Bytes
    private let rawSource: Bytes
    private let originMap: [Int]?
    let options: MarkdownOptions
    var depthLimit: Int { options.contains(.extendedNesting) ? 1024 : 24 }

    static func read(
        _ bytes: Bytes,
        options: MarkdownOptions,
        definitions: Definitions = Definitions(),
        trackPrefix: Bool = false,
        baseOffset: Int = 0,
        needsBoundary: Bool = false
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
                let normalized = bytes.normalized(offsets: .bytes, expandIndent: false)
                var recorder = SourceSpanRecorder(offsetMap: normalized.map, baseOffset: baseOffset)
                let inlines = withUnsafeMutablePointer(to: &recorder) { ptr in
                    let parser = InlineParser(references: [:], attributes: [:], options: options, recorder: ptr)
                    return normalized.bytes.withUnsafeBufferPointer { parser.parse(Bytes($0)) }
                }
                recorder.topBlockRanges.append(recorder.mapRange(0, normalized.bytes.count))
                return Result(blocks: [.paragraph(inlines)], boundary: nil, discardable: nil, definitions: definitions, sourceMap: recorder.finalize())
            }
            let parser = InlineParser(references: [:], attributes: [:], options: options)
            let normalized = bytes.normalized(offsets: .none, expandIndent: false).bytes
            let inlines = normalized.withUnsafeBufferPointer { parser.parse(Bytes($0)) }
            return Result(blocks: [.paragraph(inlines)], boundary: nil, discardable: nil, definitions: definitions, sourceMap: nil)
        }

        var reader = BlockReader(definitions: definitions, recorder: nil, source: bytes, rawSource: bytes, originMap: nil, options: options)
        reader.needsBoundary = needsBoundary
        reader.trackPrefix = trackPrefix
        if let lines = reader.scanLinesIfClean() {
            if trackRanges { return reader.resolveWithRanges(lines, baseOffset: baseOffset) }
            return reader.resolve(lines)
        }
        let normalized = bytes.normalized(offsets: trackRanges ? .bytes : (needsBoundary ? .lineEnds : .none))
        return normalized.bytes.withUnsafeBufferPointer { buffer in
            let source = Bytes(buffer)
            var reader = BlockReader(
                definitions: definitions, needsBoundary: needsBoundary, trackPrefix: trackPrefix, expandedTabs: TabCursor(ranges: normalized.tabs),
                recorder: nil, source: source, rawSource: bytes, originMap: normalized.map, options: options
            )
            let lines = reader.splitLF(source, lineCount: normalized.lineCount)
            if trackRanges { return reader.resolveWithRanges(lines, baseOffset: baseOffset) }
            return reader.resolve(lines)
        }
    }

    @inline(never)
    private func resolveWithRanges(_ lines: [Bytes], baseOffset: Int) -> Result {
        var ranges = SourceSpanRecorder(offsetMap: originMap, baseOffset: baseOffset)
        return withUnsafeMutablePointer(to: &ranges) { ptr in
            var reader = self
            reader.recorder = ptr
            return reader.resolve(lines)
        }
    }

    private mutating func resolve(_ lines: [Bytes]) -> Result {
        let outline = blocks(lines[...], depth: 0)
        expandedTabs.index = 0
        let parser = InlineParser(references: definitions.references, attributes: definitions.attributes, options: options, recorder: recorder)
        let stable = !hasNotes && boundaryDefinitionCount == definitions.count
        return Result(
            blocks: outline.map { $0.resolve(parser, tabs: &expandedTabs) },
            boundary: stable ? boundary : nil,
            discardable: stable ? discardable : nil,
            definitions: definitions,
            sourceMap: recorder?.pointee.finalize()
        )
    }

    /// CR and CRLF can be split in place, preserving original byte offsets.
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
            case ASCII.cr:
                lines.append(Bytes(base: base, start: start, end: i))
                if i + 1 < end && base[i + 1] == ASCII.lf { i += 1 }
                start = i + 1
            case ASCII.tab:
                // Only a leading run of spaces and container markers can
                // need column expansion. Prose tabs stay in the input buffer.
                switch base[start] {
                case ASCII.space, ASCII.tab, ASCII.gt, ASCII.star, ASCII.minus, ASCII.plus, ASCII.zero ... ASCII.nine:
                    return nil
                default: break
                }
            case ASCII.nul:
                return nil
            default:
                break
            }
            i += 1
        }
        if start < end { lines.append(Bytes(base: base, start: start, end: end)) }
        return lines
    }

    private func splitLF(_ input: Bytes, lineCount: Int) -> [Bytes] {
        var lines = [Bytes]()
        lines.reserveCapacity(lineCount)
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

    func interrupts(_ line: Bytes) -> Bool {
        let s = line.trimmed
        guard let first = s.first else { return true }
        if line.hasFourSpaces { return false }
        if first == ASCII.gt || Self.rule(line) { return true }
        if first == ASCII.hash {
            let level = s.countPrefix(ASCII.hash)
            let tail = s.dropFirst(level)
            if level <= 6 && (tail.isEmpty || tail.first == ASCII.space || tail.first == ASCII.tab) {
                return true
            }
        }
        if first == ASCII.backtick && s.begins(ASCII.backtick, ASCII.backtick, ASCII.backtick)
            && !s.dropFirst(s.countPrefix(ASCII.backtick)).contains(ASCII.backtick)
        {
            return true
        }
        if first == ASCII.tilde && s.begins(ASCII.tilde, ASCII.tilde, ASCII.tilde) {
            return true
        }
        if options.contains(.math),
            (first == ASCII.dollar && s.begins(ASCII.dollar, ASCII.dollar))
                || (first == ASCII.backslash && s.begins(ASCII.backslash, ASCII.lbracket))
        {
            return true
        }
        if let m = ListMarker(line), m.start == nil || m.start == 1, !line.dropFirst(m.contentOffset).isBlank { return true }
        return first == ASCII.lt && HTML.terminator(s, interrupt: true) != nil
    }

    mutating func blocks(_ lines: ArraySlice<Bytes>, depth: Int, resuming: Continuation? = nil) -> [Outline] {
        var result = [Outline]()
        var paragraph = [Bytes]()
        let rec = recorder
        let sourceBase = source.base
        let isTopLevel = depth == 0
        @inline(__always)
        func recordBlock(_ kind: MarkdownSpan.Kind, startLine: Bytes, endLine: Bytes) {
            rec?.pointee.recordBlock(kind, startLine: startLine, endLine: endLine, sourceBase: sourceBase, isTopLevel: isTopLevel)
        }
        let canUseSource = expandedTabs.isEmpty
        func flush(level: Int? = nil, underline: Bytes? = nil) {
            guard let first = paragraph.first else { return }
            if let rec {
                let kind = level.map { MarkdownSpan.Kind.heading(level: $0) } ?? .paragraph
                rec.pointee.recordBlock(kind, startLine: first, endLine: underline ?? paragraph[paragraph.count - 1], sourceBase: sourceBase, isTopLevel: isTopLevel)
            }
            // Store slices directly when the inline text is already contiguous.
            // Only retain the array when the lines need to be joined later.
            if paragraph.count == 1 {
                result.append(.prose(first.trimmed, level: level))
            } else if canUseSource, let text = Outline.contiguousProse(paragraph) {
                result.append(.prose(text, level: level))
            } else {
                result.append(.multiline(paragraph, level: level))
                // The outline owns the previous buffer. Start with room for
                // another pair of lines without retaining a long paragraph's capacity.
                paragraph = []
                paragraph.reserveCapacity(2)
                return
            }
            paragraph.removeAll(keepingCapacity: true)
        }
        let trackRanges = rec != nil
        var i = lines.startIndex
        let end = lines.endIndex
        if let resuming, i < end {
            // The first line was already accepted as lazy. Re-enter its open
            // containers without consuming any markers from the line itself.
            switch resuming {
            case .quote(let child):
                let first = lines[i]
                i += 1
                result.append(readBlockQuote(firstLine: first, lines: lines, index: &i, depth: depth, resuming: child))
            case .item(let marker, let child):
                result.append(list(lines, index: &i, marker: marker, depth: depth, resuming: child))
            case .paragraph:
                let first = lines[i]
                i += 1
                // An explicit delimiter can convert the last lazy line into a table header.
                if options.contains(.tables), i < end, let alignment = tableAlignment(header: first.trimmed, delimiter: lines[i]) {
                    result.append(readTable(header: first.trimmed, alignment: alignment, lines: lines, index: &i))
                } else {
                    paragraph.append(first)
                }
            }
        }
        while i < end {
            let blockStartIdx = i
            let line = lines[i]
            let s = line.trimmed
            i += 1
            if s.isEmpty {
                flush()
                if needsBoundary && isTopLevel {
                    recordBoundaryIfStable(line: line, lineIndex: blockStartIdx, result: result)
                }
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
            if !paragraph.isEmpty, first == ASCII.minus || first == ASCII.eq, s.countPrefix(first) == s.count,
                !isLazyContinuation(line)
            {
                let level = first == ASCII.eq ? 1 : 2
                flush(level: level, underline: line)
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
                    result.append(.prose(tail.trimmed, level: level))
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
            if depth < depthLimit, let marker = ListMarker(line), paragraph.isEmpty || ((marker.start ?? 1) == 1 && !line.dropFirst(marker.contentOffset).isBlank) {
                flush()
                i -= 1
                let block = list(lines, index: &i, marker: marker, depth: depth)
                if trackRanges { recordBlock(.list, startLine: lines[blockStartIdx], endLine: lines[i - 1]) }
                result.append(block)
                continue
            }
            if options.contains(.tables), i < end, let alignment = tableAlignment(header: s, delimiter: lines[i]) {
                flush()
                let block = readTable(header: s, alignment: alignment, lines: lines, index: &i)
                if trackRanges { recordBlock(.table, startLine: lines[blockStartIdx], endLine: lines[i - 1]) }
                result.append(block)
                continue
            }
            paragraph.append(line)
        }
        flush()
        if probing {
            switch result.last {
            case .prose(_, level: nil), .multiline(_, level: nil): openParagraph = .paragraph
            case .quote, .list: break // The container recorded its last child's state.
            default: openParagraph = nil
            }
        }
        return result
    }

    // MARK: - Block helpers

    private mutating func recordBoundaryIfStable(line: Bytes, lineIndex: Int, result: [Outline]) {
        // Only completed top-level blank lines can close a stable prefix.
        // A list may still gain items across blank lines.
        guard !pendingMath else { return }
        if case .list = result.last { return }
        let nextNormOffset = line.endIndex + 1
        let rawOffset: Int
        if let originMap {
            // Without source ranges the stream only maps physical line ends.
            let index = options.contains(.sourceRanges) ? nextNormOffset : lineIndex
            guard index < originMap.count else { return }
            rawOffset = originMap[index]
            guard rawOffset < rawSource.endIndex else { return }
        } else {
            guard source.base == rawSource.base, line.endIndex < source.endIndex else { return }
            if source[line.endIndex] == ASCII.cr {
                // A trailing CR may acquire an LF in the next chunk.
                guard nextNormOffset < source.endIndex else { return }
                rawOffset = nextNormOffset + (source[nextNormOffset] == ASCII.lf ? 1 : 0)
                guard rawOffset < source.endIndex else { return }
            } else {
                rawOffset = nextNormOffset
            }
        }
        let next = Boundary(offset: rawOffset, count: result.count)
        // A later definition can only affect a block containing '['.
        // Retain from the preceding safe boundary, even if a single
        // chunk includes both the stable prefix and the first link.
        if trackPrefix {
            let start = boundary?.offset ?? rawSource.startIndex
            if rawSource[start ..< rawOffset].contains(ASCII.lbracket) {
                trackPrefix = false
            } else {
                discardable = next
            }
        }
        boundary = next
        boundaryDefinitionCount = definitions.count
    }

    private mutating func readIndentedCode(firstLine: Bytes, startIdx: Int, lines: ArraySlice<Bytes>, index i: inout Int) -> (Outline, Int) {
        var code = [UInt8]()
        var gap = [UInt8]()
        expandedTabs.append(firstLine.dropFirst(4), to: &code)
        code.append(ASCII.lf)
        var lastCodeIdx = startIdx
        let end = lines.endIndex
        while i < end {
            let next = lines[i]
            if next.isBlank {
                expandedTabs.append(next.dropFirst(4), to: &gap)
                gap.append(ASCII.lf)
            } else if next.hasFourSpaces {
                if !gap.isEmpty {
                    code.append(contentsOf: gap)
                    gap.removeAll(keepingCapacity: true)
                }
                expandedTabs.append(next.dropFirst(4), to: &code)
                code.append(ASCII.lf)
                lastCodeIdx = i
            } else {
                break
            }
            i += 1
        }
        return (.literal(.code(language: "", source: String(decoding: code, as: UTF8.self), isClosed: true)), lastCodeIdx)
    }

    private mutating func readHTMLBlock(firstLine: Bytes, terminator: HTMLBlockEnd, lines: ArraySlice<Bytes>, index i: inout Int) -> Outline {
        var html = [UInt8]()
        expandedTabs.append(firstLine, to: &html)
        html.append(ASCII.lf)
        let end = lines.endIndex
        while i < end {
            switch terminator {
            case .literal(let term):
                if Self.containsCaseInsensitive(lines[i - 1], term) { return .literal(.html(String(decoding: html, as: UTF8.self))) }
            case .blankLine:
                if lines[i].isBlank { return .literal(.html(String(decoding: html, as: UTF8.self))) }
            }
            expandedTabs.append(lines[i], to: &html)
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

    private mutating func readFencedCode(line: Bytes, trimmed s: Bytes, lines: ArraySlice<Bytes>, index i: inout Int) -> Outline {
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
            let strip = openingIndent == 0 ? 0 : min(openingIndent, next.countPrefix(ASCII.space))
            expandedTabs.append(next.dropFirst(strip), to: &code)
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
            let savedTabCursor = expandedTabs.index
            var raw = [UInt8]()
            for k in (i - 1) ..< j {
                if k > i - 1 { raw.append(ASCII.lf) }
                expandedTabs.append(lines[k], to: &raw)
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
            expandedTabs.index = savedTabCursor
        } else if j == end {
            pendingMath = true
        }
        return nil
    }

    private mutating func readBlockQuote(
        firstLine: Bytes, lines: ArraySlice<Bytes>, index i: inout Int, depth: Int, resuming: Continuation? = nil
    ) -> Outline {
        func unquote(_ line: Bytes) -> Bytes {
            let tail = line.dropFirst(line.countPrefix(ASCII.space) + 1)
            return tail.first == ASCII.space ? tail.dropFirst() : tail
        }
        var quote = [resuming == nil ? unquote(firstLine) : firstLine]
        var lastLazy = resuming.map { LazyLine(index: 0, context: $0) }
        let end = lines.endIndex
        while i < end {
            let next = lines[i]
            let nextTrimmed = next.trimmed
            if nextTrimmed.first == ASCII.gt && !next.hasFourSpaces {
                quote.append(unquote(next))
            } else if !interrupts(next), next.hasFourSpaces || ListMarker(next) == nil,
                canContinue(quote, after: &lastLazy, depth: depth + 1)
            {
                markLazyContinuation(next)
                quote.append(next)
            } else {
                break
            }
            i += 1
        }
        var count = 1
        if quote.count == 1 && resuming == nil && !probing {
            while quote[0].first == ASCII.gt && (options.contains(.extendedNesting) || count + depth < depthLimit) {
                quote[0] = unquote(quote[0])
                count += 1
            }
        }
        let children = blocks(quote[...], depth: depth + count, resuming: resuming)
        if let child = openParagraph { openParagraph = .quote(child) }
        return .quote(count, children)
    }

    // Only remember lines that a child could reinterpret as list indentation,
    // a Setext underline or a table delimiter.
    mutating func markLazyContinuation(_ line: Bytes) {
        if !line.hasFourSpaces {
            switch line.trimmed.first {
            case ASCII.eq, ASCII.minus, ASCII.colon, ASCII.pipe: break
            default: return
            }
        }
        ensureContinuationCache().lazyStarts.insert(line.startIndex)
    }

    func isLazyContinuation(_ line: Bytes) -> Bool {
        continuationCache?.lazyStarts.contains(line.startIndex) == true
    }

    @inline(__always)
    private func tableAlignment(header: Bytes, delimiter: Bytes) -> [MarkdownTable.Alignment]? {
        guard header.count > 1, header.contains(ASCII.pipe) || delimiter.contains(ASCII.vt) || delimiter.contains(ASCII.ff),
            !isLazyContinuation(delimiter),
            let alignment = Self.tableAlignment(delimiter.trimmed), Self.cellCount(header) == alignment.count
        else { return nil }
        return alignment
    }

    private func readTable(header: Bytes, alignment: [MarkdownTable.Alignment], lines: ArraySlice<Bytes>, index i: inout Int) -> Outline {
        i += 1
        var rows = [Bytes]()
        let end = lines.endIndex
        while i < end && !lines[i].isBlank && !interrupts(lines[i]) {
            rows.append(lines[i].trimmed)
            i += 1
        }
        return .table(alignment, header, rows)
    }

    // Only probes build this path. Resuming from the last lazy line with its
    // list markers preserves indentation and ordered-list continuation rules.
    indirect enum Continuation {
        case paragraph
        case quote(Continuation)
        case item(ListMarker, Continuation)
    }

    struct LazyLine {
        let index: Int
        let context: Continuation
    }

    private final class ContinuationCache {
        struct Key: Hashable {
            let start: Int
            let end: Int
            let depth: Int
            let continuing: Bool
        }
        var entries = [Key: Continuation?]()
        // An explicit marker advances the slice start. At the same offset a
        // lazy line stays lazy in every child. Share marks across probes to
        // avoid copying the growing set for each nested continuation.
        var lazyStarts = Set<Int>()
    }

    private mutating func ensureContinuationCache() -> ContinuationCache {
        if let continuationCache { return continuationCache }
        let cache = ContinuationCache()
        continuationCache = cache
        return cache
    }

    mutating func canContinue(_ body: [Bytes], after lastLazy: inout LazyLine?, depth: Int) -> Bool {
        guard let last = body.last, !last.isBlank else { return false }
        if let previous = lastLazy, previous.index == body.count - 1 {
            lastLazy = LazyLine(index: body.count, context: previous.context)
            return true
        }
        let tail = body[(lastLazy?.index ?? 0)...]
        // Plain text at the current level needs no probe. Inside a nested
        // container the same text could instead end a list or a quote.
        if tail.count == (lastLazy == nil ? 1 : 2), !last.hasFourSpaces, let first = last.trimmed.first,
            first.isASCIIAlpha || first >= 128, case .paragraph = lastLazy?.context ?? .paragraph
        {
            lastLazy = LazyLine(index: body.count, context: .paragraph)
            return true
        }
        let key = ContinuationCache.Key(
            start: tail[tail.startIndex].startIndex, end: last.endIndex, depth: depth, continuing: lastLazy != nil
        )
        // Nested probes and the final parse can ask about the same prefix.
        let cache = ensureContinuationCache()
        let context: Continuation?
        if let cached = cache.entries[key] {
            context = cached
        } else {
            var probe = self
            probe.probing = true
            probe.openParagraph = nil
            probe.recorder = nil
            probe.definitions = Definitions()
            _ = probe.blocks(tail, depth: depth, resuming: lastLazy?.context)
            context = probe.openParagraph
            cache.entries.updateValue(context, forKey: key)
        }
        guard let context else { return false }
        lastLazy = LazyLine(index: body.count, context: context)
        return true
    }
}

/// Block parsing and inline resolution each visit slices in source order.
/// Restore only whole tabs, leaving any partially consumed indentation as spaces.
private struct TabCursor {
    private let ranges: [Range<Int>]
    var index = 0
    var isEmpty: Bool { ranges.isEmpty }

    init(ranges: [Range<Int>]) {
        self.ranges = ranges
    }

    @inline(__always)
    mutating func append(_ line: Bytes, to output: inout [UInt8]) {
        guard index < ranges.count else {
            line.append(to: &output)
            return
        }
        var map: [Int]?
        restoreTabs(line, to: &output, map: &map)
    }

    @inline(__always)
    mutating func append(_ line: Bytes, to output: inout [UInt8], map: inout [Int]?) {
        if index == ranges.count || ranges[index].lowerBound >= line.endIndex {
            line.append(to: &output)
            map?.append(contentsOf: line.startIndex ..< line.endIndex)
            return
        }
        restoreTabs(line, to: &output, map: &map)
    }

    private mutating func restoreTabs(_ line: Bytes, to output: inout [UInt8], map: inout [Int]?) {
        while index < ranges.count && ranges[index].lowerBound < line.startIndex {
            index += 1
        }
        var start = line.startIndex
        while index < ranges.count {
            let tab = ranges[index]
            if tab.upperBound > line.endIndex { break }
            if start < tab.lowerBound {
                line[start ..< tab.lowerBound].append(to: &output)
                map?.append(contentsOf: start ..< tab.lowerBound)
            }
            output.append(ASCII.tab)
            map?.append(tab.lowerBound)
            start = tab.upperBound
            index += 1
        }
        line[start...].append(to: &output)
        map?.append(contentsOf: start ..< line.endIndex)
    }
}
