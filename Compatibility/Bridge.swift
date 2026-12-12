import Foundation
import MarkdownSyntax

struct MarkupParser {
    static func parseString(_ string: String, source: URL?, options: ParseOptions) -> Document {
        var dialect: MarkdownOptions = [.tables, .tasks, .strikethrough, .singleTilde, .attributes]
        if options.contains(.parseSymbolLinks) { dialect.insert(.symbols) }
        if !options.contains(.disableSmartOpts) { dialect.insert(.smart) }
        let tree = MarkdownDocument(parsing: string, options: dialect)
        let bridge = Bridge(source: source, input: string, options: options)
        let raw = RawMarkup.document(parsedRange: bridge.documentRange, tree.blocks.map(bridge.convert))
        let data = _MarkupData(AbsoluteRawMarkup(markup: raw, metadata: MarkupMetadata(id: .newRoot(), indexInParent: 0)))
        return Document(data)
    }
}

private final class Bridge {
    let source: URL?
    let bytes: [UInt8]
    var cursor = 0
    // CommonMark positions inline tokens in the logical paragraph, using the
    // first line's indentation for continuations, even after dedenting.
    var inlineIndent = 0
    var continuation = false
    var starts = [0]
    let options: ParseOptions
    init(source: URL?, input: String, options: ParseOptions) {
        self.source = source
        self.bytes = Array(input.utf8)
        for index in bytes.indices where bytes[index] == 10 { starts.append(index + 1) }
        self.options = options
    }
    // Project node extents back onto UTF-8 positions used by the upstream model.
    var documentRange: SourceRange? {
        guard !bytes.isEmpty else { return nil }
        return span(0, bytes.count - (bytes.last == 10 ? 1 : 0))
    }
    func location(_ offset: Int) -> SourceLocation {
        var lo = 0, hi = starts.count
        while lo + 1 < hi {
            let mid = (lo + hi) / 2
            if starts[mid] <= offset { lo = mid } else { hi = mid }
        }
        let col = offset - starts[lo]
        return SourceLocation(line: lo + 1, column: col + 1 + (continuation ? inlineIndent : 0), source: source)
    }
    func span(_ start: Int, _ end: Int? = nil) -> SourceRange {
        location(start) ..< location(max(start, end ?? cursor))
    }
    var byte: UInt8? { cursor < bytes.count ? bytes[cursor] : nil }
    var eol: Int { bytes[cursor...].firstIndex(of: 10) ?? bytes.count }
    func advance(_ n: Int) { cursor = min(cursor + n, bytes.count) }
    func spaces() { while byte == 32 || byte == 9 { advance(1) } }
    func skip() { while byte == 10 || byte == 32 || byte == 9 { advance(1) } }
    func blankLines() {
        while byte == 10 && cursor + 1 < bytes.count && bytes[cursor + 1] == 10 { advance(1) }
    }
    func convert(_ b: MarkdownBlock) -> RawMarkup {
        skip()
        if byte == 62, case .list = b {
            advance(1)
            spaces()
        }
        let start = cursor
        switch b {
        case let .paragraph(c):
            let lineStart = starts[location(start).line - 1]
            inlineIndent = bytes[lineStart ..< start].allSatisfy { $0 == 32 } ? start - lineStart : 0
            let inlines = c.map(convert)
            continuation = false
            inlineIndent = 0
            cursor = eol
            return .paragraph(parsedRange: span(start), inlines)
        case let .heading(l, c):
            while byte == 35 { advance(1) }
            spaces()
            let inlines = c.map(convert)
            cursor = eol
            return .heading(level: l, parsedRange: span(start), inlines)
        case let .quote(c):
            if byte == 62 { advance(1) }
            let children = c.map(convert)
            return .blockQuote(parsedRange: span(start), children)
        case let .html(s):
            for _ in s.split(separator: "\n", omittingEmptySubsequences: false).dropLast() {
                cursor = eol
                advance(1)
            }
            if cursor > 0 && bytes[cursor - 1] == 10 { cursor -= 1 }
            return .htmlBlock(parsedRange: span(start), html: s)
        case let .code(lang, s, closed):
            let fenced = byte == 96 || byte == 126
            if fenced {
                cursor = eol
                advance(1)
            }
            for b in s.utf8 where b == 10 {
                cursor = eol
                advance(1)
            }
            if fenced && closed {
                cursor = eol
            } else if cursor > 0 && bytes[cursor - 1] == 10 {
                cursor -= 1
                blankLines()
            }
            let codeStart = fenced ? start : min(start, starts[location(start).line - 1] + 4)
            return .codeBlock(parsedRange: span(codeStart), code: s, language: lang.isEmpty ? nil : lang)
        case .thematicBreak:
            cursor = eol
            blankLines()
            return .thematicBreak(parsedRange: span(start))
        case let .list(startIndex, items):
            var result = [RawMarkup]()
            for item in items {
                skip()
                if byte == 62 {
                    advance(1)
                    spaces()
                }
                let pos = cursor
                while let n = byte, (48 ... 57).contains(n) { advance(1) }
                advance(1)
                spaces()
                if item.checked != nil {
                    advance(3)
                    spaces()
                }
                let children = item.blocks.map(convert)
                blankLines()
                result.append(.listItem(checkbox: item.checked.map { $0 ? .checked : .unchecked }, parsedRange: span(pos), children))
            }
            if let startIndex { return .orderedList(parsedRange: span(start), result, startIndex: UInt(startIndex)) }
            return .unorderedList(parsedRange: span(start), result)
        case let .table(t): return table(t)
        case .math, .footnoteDefinition: preconditionFailure("Disabled in the reference dialect")
        }
    }
    func convert(_ n: MarkdownInline) -> RawMarkup {
        let start = cursor
        switch n {
        case .softBreak, .hardBreak:
            cursor = eol
            advance(1)
            spaces()
            while byte == 62 {
                advance(1)
                spaces()
            }
            continuation = inlineIndent > 0
            return n == .softBreak ? .softBreak(parsedRange: nil) : .lineBreak(parsedRange: nil)
        case .text(let text):
            if bytes[cursor...].starts(with: text.utf8) {
                advance(text.utf8.count)
            } else {
                for c in text {
                    if byte == 92 { advance(1) }
                    if byte == 38, c != "&", let close = bytes[cursor...].prefix(34).firstIndex(of: 59) {
                        cursor = close + 1
                        continue
                    }
                    if byte == 45 && (c == "–" || c == "—") { advance(c == "–" ? 2 : 3) } else if byte == 34 || byte == 39 { advance(1) } else { advance(String(c).utf8.count) }
                }
            }
            if bytes[cursor...].starts(with: [32, 32]) && bytes[cursor ..< eol].allSatisfy({ $0 == 32 }) { cursor = eol }
            return .text(parsedRange: span(start), string: text)
        case .html(let html):
            advance(html.utf8.count)
            return .inlineHTML(parsedRange: span(start), html: html)
        case .code(let s), .symbol(let s):
            let width = bytes[cursor...].prefix { $0 == 96 }.count
            advance(width)
            if width > 0 {
                while cursor < bytes.count {
                    if byte == 96 {
                        let size = bytes[cursor...].prefix { $0 == 96 }.count
                        advance(size)
                        if size == width { break }
                    } else {
                        advance(1)
                    }
                }
            }
            if case .symbol = n { return .symbolLink(parsedRange: span(start), destination: s) }
            return .inlineCode(parsedRange: span(start), code: s)
        case .emphasis(let c), .strong(let c), .strikethrough(let c):
            let width: Int
            switch n {
            case .strong: width = 2
            case .strikethrough: width = bytes[cursor...].starts(with: [126, 126]) ? 2 : 1
            default: width = 1
            }
            advance(width)
            let children = c.map(convert)
            advance(width)
            switch n {
            case .strong: return .strong(parsedRange: span(start), children)
            case .strikethrough: return .strikethrough(parsedRange: span(start), children)
            default: return .emphasis(parsedRange: span(start), children)
            }
        case .attributes(_, let c), .image(_, let c), .link(_, let c):
            let angle = byte == 60
            if byte == 94 || byte == 33 { advance(1) }
            advance(1)
            let children = c.map(convert)
            advance(1)
            if !angle && (byte == 40 || byte == 91) {
                let open = byte
                let close: UInt8 = open == 40 ? 41 : 93
                var nesting = 1
                advance(1)
                while cursor < bytes.count && nesting > 0 {
                    if byte == close { nesting -= 1 }
                    if byte == open { nesting += 1 }
                    advance(1)
                }
            }
            switch n {
            case let .attributes(a, _): return .inlineAttributes(attributes: a, parsedRange: span(start), children)
            case let .link(t, _): return .link(destination: t.url.isEmpty ? nil : t.url, title: t.title, parsedRange: span(start), children)
            case let .image(t, _): return .image(source: t.url, title: t.title, parsedRange: span(start), children)
            default: preconditionFailure()
            }
        case .math, .footnoteReference: preconditionFailure("Disabled in the reference dialect")
        }
    }

    struct Cell {
        var width: UInt = 1
        var height: UInt = 1
        let range: SourceRange
        let nodes: [RawMarkup]
        var markup: RawMarkup {
            .tableCell(parsedRange: range, colspan: width, rowspan: height, height == 0 ? [] : nodes)
        }
    }
    func cells(_ row: MarkdownTable.Row) -> [Cell] {
        let end = eol
        if byte == 124 { advance(1) }
        var result = [Cell]()
        var previous = 0
        for (idx, content) in row.enumerated() {
            let start = cursor
            var until = start
            while until < end {
                if bytes[until] == 124 && (until == start || bytes[until - 1] != 92) { break }
                until += 1
            }
            spaces()
            let children = content.map(convert)
            cursor = min(end, until + 1)
            var cell = Cell(range: span(start, until), nodes: children)
            if start == until && start < end && idx > 0 {
                result[previous].width += 1
                cell = Cell(width: 0, range: span(start, cursor), nodes: [])
            } else {
                previous = idx
            }
            result.append(cell)
        }
        cursor = end
        return result
    }
    func table(_ table: MarkdownTable) -> RawMarkup {
        let start = cursor
        let alignment: [Table.ColumnAlignment?] = table.alignments.map {
            switch $0 {
            case .left: .left
            case .right: .right
            case .center: .center
            default: nil
            }
        }
        let header = cells(table.header)
        let head = RawMarkup.tableHead(parsedRange: span(start), columns: header.map(\.markup))
        advance(1)
        cursor = eol
        var rows = [[Cell]]()
        var ranges = [SourceRange]()
        var origins = [Int](repeating: 0, count: alignment.count)
        for (index, row) in table.rows.enumerated() {
            advance(1)
            let pos = cursor
            var line = cells(row)
            for j in line.indices {
                if index > 0 && row[j] == [.text("^")] && rows[origins[j]][j].width == line[j].width {
                    rows[origins[j]][j].height += 1
                    line[j].height = 0
                } else {
                    origins[j] = index
                }
            }
            ranges.append(span(pos))
            rows.append(line)
        }
        let body = RawMarkup.tableBody(
            parsedRange: ranges.first.map { $0.lowerBound ..< location(cursor) },
            rows:
                zip(rows, ranges).map { .tableRow(parsedRange: $1, $0.map(\.markup)) })
        return .table(columnAlignments: alignment, parsedRange: span(start), header: head, body: body)
    }
}
