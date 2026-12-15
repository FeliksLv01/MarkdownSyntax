import Foundation
import MarkdownSyntax

// Unfiltered HTML for comparison with cmark --unsafe. Never use as a sanitizer.
func escape(_ text: String) -> String {
    var result = ""
    for scalar in text.unicodeScalars {
        switch scalar.value {
        case 38: result += "&amp;"
        case 60: result += "&lt;"
        case 62: result += "&gt;"
        case 34: result += "&quot;"
        default: result.unicodeScalars.append(scalar)
        }
    }
    return result
}
func href(_ value: String) -> String {
    let chars = CharacterSet(charactersIn: "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ;/?:@&=+$,-_.!~*'()#%")
    return escape(value.addingPercentEncoding(withAllowedCharacters: chars) ?? "").replacingOccurrences(of: "'", with: "&#x27;")
}
final class Probe: Decodable {
    private enum CodingKeys: String, CodingKey { case markdown, extensions }
    var notes = [String: [MarkdownBlock]]()
    var order = [String]()
    var counts = [String: Int]()
    let markdown: String
    let extensions: [String]
    func html() -> String {
        var options: MarkdownOptions = []
        for ext in extensions {
            switch ext {
            case "cjkFriendlyEmphasis": options.insert(.cjkFriendlyEmphasis)
            case "extendedNesting": options.insert(.extendedNesting)
            case "table": options.insert(.tables)
            case "tasklist": options.insert(.tasks)
            case "strikethrough": options.formUnion([.strikethrough, .singleTilde])
            case "footnotes": options.insert(.footnotes)
            case "smart": options.insert(.smart)
            case "autolink": options.insert(.autolinks)
            default: break
            }
        }
        var blocks = MarkdownDocument(parsing: markdown, options: options).blocks
        if extensions.contains("roundtrip") {
            let output = Writer().blocks(blocks)
            blocks = MarkdownDocument(parsing: output, options: options).blocks
        }
        for case let .footnoteDefinition(key, body) in blocks { notes[key] = body }
        var html = blocks.map(block).joined()
        if order.isEmpty { return html }
        html += "<section class=\"footnotes\" data-footnotes>\n<ol>\n"
        var bodies = [String]()
        while bodies.count < order.count {
            let note = order[bodies.count]
            bodies.append(notes[note, default: []].map(block).joined())
        }
        for (index, key) in order.enumerated() {
            html += "<li id=\"fn-\(href(key))\">\n"
            var body = bodies[index]
            let refs = (1 ... counts[key, default: 1]).map { n -> String in
                let suffix = n == 1 ? "" : "-\(n)"
                let idx = "\(index+1)" + suffix
                let sup = n == 1 ? "" : "<sup class=\"footnote-ref\">\(n)</sup>"
                return "<a href=\"#fnref-\(href(key))\(suffix)\" class=\"footnote-backref\" data-footnote-backref data-footnote-backref-idx=\"\(idx)\" aria-label=\"Back to reference \(idx)\">↩\(sup)</a>"
            }.joined(separator: " ")
            if body.hasSuffix("</p>\n") { body = String(body.dropLast(5)) + " " + refs + "</p>\n" } else { body += refs + "\n" }
            html += body + "</li>\n"
        }
        return html + "</ol>\n</section>\n"
    }
    func raw(_ s: String) -> String {
        guard extensions.contains("tagfilter") else { return s }
        return s.replacingOccurrences(of: #"(?i)<(?=/?(?:title|textarea|style|xmp|iframe|noembed|noframes|script|plaintext)(?:\s|/?>))"#, with: "&lt;", options: .regularExpression)
    }
    func prose(_ text: [MarkdownInline], alt: Bool = false, strong: Bool = false) -> String {
        enum Event {
            case node(MarkdownInline, Bool)
            case end(String)
        }
        var events = text.reversed().map { Event.node($0, strong) }
        var result = ""
        while let event = events.popLast() {
            guard case let .node(node, parentStrong) = event else {
                if case let .end(s) = event { result += s }
                continue
            }
            func wrap(_ tag: String, _ content: [MarkdownInline]) {
                let write = !alt && !(parentStrong && tag == "strong")
                if write {
                    result += "<" + tag + ">"
                    events.append(.end("</" + tag + ">"))
                }
                for child in content.reversed() { events.append(.node(child, tag == "strong")) }
            }
            switch node {
            case .strong(let c): wrap("strong", c)
            case .emphasis(let c): wrap("em", c)
            case .strikethrough(let c): wrap("del", c)
            default: result += leaf(node, alt: alt)
            }
        }
        return result
    }
    func leaf(_ n: MarkdownInline, alt: Bool) -> String {
        switch n {
        case .footnoteReference(let key):
            guard notes[key] != nil else { return escape("[^" + key + "]") }
            if counts[key] == nil { order.append(key) }
            counts[key, default: 0] += 1
            let n = counts[key]!
            let suffix = n == 1 ? "" : "-\(n)"
            return "<sup class=\"footnote-ref\"><a href=\"#fn-\(href(key))\" id=\"fnref-\(href(key))\(suffix)\" data-footnote-ref>\(order.firstIndex(of:key)!+1)</a></sup>"
        case .text(let s), .math(let s), .symbol(let s): return escape(s)
        case .html(let s): return alt ? escape(s) : raw(s)
        case .attributes(_, let c): return prose(c, alt: alt)
        case .code(let s): return alt ? escape(s) : "<code>" + escape(s) + "</code>"
        case .strong, .emphasis, .strikethrough: preconditionFailure()
        case .softBreak: return alt ? " " : "\n"
        case .hardBreak: return alt ? " " : "<br />\n"
        case .link(let t, let c), .image(let t, let c):
            if alt { return prose(c, alt: true) }
            let title = t.title.flatMap { $0.isEmpty ? nil : " title=\"\(escape($0))\"" } ?? ""
            if case .image = n { return "<img src=\"\(href(t.url))\" alt=\"\(prose(c,alt:true))\"\(title) />" }
            return "<a href=\"\(href(t.url))\"\(title)>\(prose(c))</a>"
        }
    }
    func block(_ b: MarkdownBlock) -> String {
        switch b {
        case .footnoteDefinition: return ""
        case .paragraph(let c): return "<p>\(prose(c))</p>\n"
        case .heading(let l, let c): return "<h\(l)>\(prose(c))</h\(l)>\n"
        case .quote(var c):
            var count = 1
            while c.count == 1, case .quote(let children) = c[0] {
                count += 1
                c = children
            }
            return String(repeating: "<blockquote>\n", count: count) + c.map(block).joined() + String(repeating: "</blockquote>\n", count: count)
        case .code(let lang, let s, _):
            let parts = lang.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            var attrs = parts.first.map { " class=\"language-\(escape(String($0)))\"" } ?? ""
            if extensions.contains("full"), parts.count > 1 { attrs += " data-meta=\"\(escape(String(parts[1])))\"" }
            return "<pre><code\(attrs)>\(escape(s))</code></pre>\n"
        case .html(let s): return raw(s)
        case .math(let s): return escape(s)
        case .thematicBreak: return "<hr />\n"
        case .list(let start, let items):
            let tag = start == nil ? "ul" : "ol"
            let attr = start.flatMap { $0 == 1 ? nil : " start=\"\($0)\"" } ?? ""
            var result = "<\(tag)\(attr)>\n"
            for item in items {
                result += "<li>"
                if let checked = item.checked {
                    result += "<input type=\"checkbox\"" + (checked ? " checked=\"\"" : "") + " disabled=\"\" /> "
                }
                for (i, n) in item.blocks.enumerated() {
                    if case let .paragraph(c) = n, !item.loose {
                        result += prose(c)
                    } else {
                        if i == 0 || !result.hasSuffix("\n") { result += "\n" }
                        result += block(n)
                    }
                }
                result += "</li>\n"
            }
            return result + "</\(tag)>\n"
        case .table(let t):
            func row(_ cells: MarkdownTable.Row, _ tag: String) -> String {
                var s = "<tr>\n"
                for (a, c) in zip(t.alignments, cells) {
                    var attr = ""
                    if a != .unspecified {
                        attr = extensions.contains("style") ? " style=\"text-align: \(a)\"" : " align=\"\(a)\""
                    }
                    s += "<\(tag)\(attr)>\(prose(c))</\(tag)>\n"
                }
                return s + "</tr>\n"
            }
            return "<table>\n<thead>\n" + row(t.header, "th") + "</thead>\n" + (t.rows.isEmpty ? "" : "<tbody>\n" + t.rows.map { row($0, "td") }.joined() + "</tbody>\n") + "</table>\n"
        }
    }
}
func run() throws {
    let tests = try JSONDecoder().decode([Probe].self, from: FileHandle.standardInput.readDataToEndOfFile())
    let output = tests.map { $0.html() }
    FileHandle.standardOutput.write(try JSONEncoder().encode(output))
}

// Extremely deep trees also consume stack space during ARC destruction.
if CommandLine.arguments.contains("--stress") {
    let done = NSConditionLock(condition: 0)
    let worker = Thread {
        try! run()
        done.lock()
        done.unlock(withCondition: 1)
    }
    worker.stackSize = 128 * 1024 * 1024
    worker.start()
    done.lock(whenCondition: 1)
    done.unlock()
} else {
    try run()
}
