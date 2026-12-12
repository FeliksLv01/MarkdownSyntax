import Foundation
import MarkdownSyntax

/// Markdown emitter for parser round-trip checks. Always starts with a syntax
/// tree. Use entities where literal punctuation could open a new construct.
struct Writer {
    func blocks(_ blocks: [MarkdownBlock], separator: String = "\n\n") -> String {
        var previousList = false
        var result = [String]()
        for b in blocks {
            if case .list = b {
                if previousList { result.append("<!-- end list -->") }
                previousList = true
            } else {
                previousList = false
            }
            result.append(block(b))
        }
        return result.joined(separator: separator)
    }
    func literal(_ s: String) -> String {
        var text = ""
        for c in s.unicodeScalars {
            if CharacterSet.alphanumerics.contains(c) { text.unicodeScalars.append(c) } else { text += "&#\(c.value);" }
        }
        return text
    }
    func span(_ nodes: [MarkdownInline]) -> String {
        nodes.map { node -> String in
            switch node {
            case let .text(s): return literal(s)
            case let .html(s): return s
            case .softBreak: return "\n"
            case .hardBreak: return "\\\n"
            case .strong(let c): return "**" + span(c) + "**"
            case .emphasis(let c):
                let body = span(c)
                let marker = body.first == "*" && !body.hasPrefix("**") ? "_" : "*"
                return marker + body + marker
            case .strikethrough(let c): return "~~" + span(c) + "~~"
            case .code(let s), .symbol(let s):
                let pad = s.hasPrefix("`") || s.hasSuffix("`") || (s.first == " " && s.last == " " && s.contains { $0 != " " })
                var ticks = "`"
                while s.contains(ticks) { ticks += "`" }
                return ticks + (pad ? " " + s + " " : s) + ticks
            case .link(let d, let c), .image(let d, let c):
                let title = d.title.map { " \"" + literal($0) + "\"" } ?? ""
                let marker: String
                if case .image = node { marker = "!" } else { marker = "" }
                return marker + "[" + span(c) + "](<" + literal(d.url) + ">" + title + ")"
            case .footnoteReference(let label): return "[^" + label + "]"
            case .attributes(let a, let c): return "^[" + span(c) + "](" + a + ")"
            case .math(let s): return "\\(" + s + "\\)"
            }
        }.joined()
    }
    func block(_ b: MarkdownBlock) -> String {
        switch b {
        case .paragraph(let c): return span(c)
        case .heading(let level, let c):
            let value = span(c)
            if value.contains("\n") { return value + (level == 1 ? "\n===" : "\n---") }
            return String(repeating: "#", count: level) + " " + value
        case .html(let s): return s.hasSuffix("\n") ? String(s.dropLast()) : s
        case .math(let s): return "$$\n" + s + "\n$$"
        case .thematicBreak: return "***"
        case .code(let language, let s, _):
            var fence = "```"
            while s.contains(fence) { fence += "`" }
            return fence + literal(language) + "\n" + s + fence
        case .quote(let children):
            return blocks(children).components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n")
        case .footnoteDefinition(let key, let content):
            return "[^" + key + "]:\n" + blocks(content).components(separatedBy: "\n").map { "    " + $0 }.joined(separator: "\n")
        case .list(let start, let items):
            return items.enumerated().map { i, item -> String in
                let marker = start.map { String(i + $0) + ". " } ?? "- "
                let checkbox = item.checked.map { $0 ? "[x] " : "[ ] " } ?? ""
                let indent = String(repeating: " ", count: marker.count)
                let inner = blocks(item.blocks, separator: item.loose ? "\n\n" : "\n")
                return marker + checkbox + inner.replacingOccurrences(of: "\n", with: "\n" + indent)
            }.joined(separator: items.first?.loose == true ? "\n\n" : "\n")
        case .table(let t):
            func row(_ cells: MarkdownTable.Row) -> String {
                "|" + cells.map { span($0).replacingOccurrences(of: "|", with: "\\|") }.joined(separator: "|") + "|"
            }
            let align = t.alignments.map { a -> String in
                switch a {
                case .left: ":--"
                case .center: ":-:"
                case .right: "--:"
                default: "---"
                }
            }
            return ([row(t.header), "|" + align.joined(separator: "|") + "|"] + t.rows.map(row)).joined(separator: "\n")
        }
    }
}
