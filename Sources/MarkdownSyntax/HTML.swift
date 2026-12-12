import Foundation

extension Bytes {
    func entity() -> (String, Int)? {
        guard first == 38, let semi = prefix(34).firstIndex(of: 59) else { return nil }
        let key = self[(startIndex + 1) ..< semi]
        let size = semi - startIndex + 1
        if key.first == 35 {
            let body = key.dropFirst()
            let hex = body.first == 120 || body.first == 88
            let digits = hex ? body.dropFirst() : body
            guard digits.count <= 8, digits.first != 43, digits.first != 45,
                let n = UInt32(digits.string, radix: hex ? 16 : 10)
            else { return nil }
            return (String(UnicodeScalar(n == 0 ? 0xFFFD : n) ?? "\u{FFFD}"), size)
        }
        return namedReferences[key.string].map { ($0, size) }
    }

    var unescaped: String {
        var i = startIndex
        var bytes = [UInt8]()
        while i < endIndex {
            if self[i] == 38, let (value, n) = self[i...].entity() {
                bytes += value.utf8
                i += n
                continue
            }
            if self[i] == 92 && i + 1 < endIndex && self[i + 1].asciiPunctuation { i += 1 }
            bytes.append(self[i])
            i += 1
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}

extension UInt8 {
    var asciiPunctuation: Bool {
        (33 ... 47).contains(self) || (58 ... 64).contains(self) || (91 ... 96).contains(self) || (123 ... 126).contains(self)
    }
}

/// Multiple word boundaries (e.g. slashes) can occur inside one token.
/// Scan to the end once and give the regex only the relevant UTF-8 slice.
struct AutolinkScanner {
    private var end = 0
    private var lastAt = -1

    mutating func token(_ input: Bytes, at i: Int) -> Bytes? {
        if i >= end {
            end = i
            while end < input.endIndex {
                let byte = input[end]
                if byte == 32 || byte == 60 || (9 ... 13).contains(byte) { break }
                if byte == 64 { lastAt = end }
                end += 1
            }
        }
        // The shortest valid email (a@b.c) or www. link takes five bytes.
        guard end - i >= 5 else { return nil }
        if lastAt <= i {
            // Without @ only HTTP(S), FTP and www. can start a match.
            let first = input[i] | 0x20
            let second = input[i + 1] | 0x20
            switch (first, second) {
            case (UInt8(ascii: "h"), UInt8(ascii: "t")),
                (UInt8(ascii: "f"), UInt8(ascii: "t")),
                (UInt8(ascii: "w"), UInt8(ascii: "w")):
                break
            default: return nil
            }
        }
        return input[i ..< end]
    }
}

enum HTML {
    static let tag = #"(?:</[a-zA-Z][a-zA-Z0-9-]*\s*>|<[a-zA-Z][a-zA-Z0-9-]*(?:\s+[a-zA-Z_:][a-zA-Z0-9_.:-]*(?:\s*=\s*(?:[^\s"'=<>`]+|'[^']*'|"[^"]*"))?)*\s*/?>)"#
    static let html = try! NSRegularExpression(pattern: tag + #"|<!--(?:-?>|[\s\S]*?-->)|<\?[\s\S]*?\?>|<![A-Za-z]+[^>]*>|<!\[CDATA\[[\s\S]*?\]\]>"#)
    static let uri = try! NSRegularExpression(pattern: #"<[A-Za-z][a-zA-Z0-9+.-]{1,31}:[^\x00-\x20<>]*>"#)
    static let email = #"[a-zA-Z0-9.!#$%&'*+/=?^_`{|}~-]+@[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(?:\.[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*"#
    static let mail = try! NSRegularExpression(pattern: "<" + email + ">")
    static let bare = try! NSRegularExpression(pattern: #"(?i)(?:https?://|ftp://|www\.)[^\s<]+|(?:mailto:|xmpp:)?[a-z0-9_.+-]+@[a-z0-9_-]+(?:\.[a-z0-9_-]+)+"#)
    static func match(_ regex: NSRegularExpression, _ s: String) -> String? {
        guard let hit = regex.firstMatch(in: s, options: [.anchored], range: NSRange(s.startIndex..., in: s)),
            let range = Range(hit.range, in: s)
        else { return nil }
        return String(s[range])
    }

    static func angle(_ bytes: Bytes) -> (MarkdownInline, Int)? {
        // Comments, declarations and processing instructions have their own
        // terminators. Ordinary tags and angle links usually end at the first >.
        if bytes.begins("<!") || bytes.begins("<?") {
            guard let raw = match(html, bytes.string) else { return nil }
            return (.html(raw), raw.utf8.count)
        }
        guard let stop = bytes.dropFirst().firstIndex(where: { $0 == 60 || $0 == 62 }) else { return nil }
        let prefix = bytes[...stop]
        if bytes[stop] == 62 {
            let name = prefix.dropFirst(prefix.begins("</") ? 2 : 1).dropLast()
            if let first = name.first, (97 ... 122).contains(first | 32),
                name.allSatisfy({ (97 ... 122).contains($0 | 32) || (48 ... 57).contains($0) || $0 == 45 })
            {
                return (.html(prefix.string), prefix.count)
            }
        }
        let text = prefix.string
        if let token = match(uri, text) ?? match(mail, text) {
            let label = String(token.dropFirst().dropLast())
            let link = label.contains(":") ? label : "mailto:" + label
            return (.link(.init(url: link), label: [.text(label)]), token.utf8.count)
        }
        if let raw = match(html, text) { return (.html(raw), raw.utf8.count) }
        // A quoted attribute can span the first angle bracket.
        guard prefix.endIndex < bytes.endIndex, prefix.contains(34) || prefix.contains(39),
            let raw = match(html, bytes.string)
        else { return nil }
        return (.html(raw), raw.utf8.count)
    }

    static func autolink(_ bytes: Bytes) -> (MarkdownInline, Int)? {
        guard var s = match(bare, bytes.string) else { return nil }
        let url = s.contains("://") || s.lowercased().hasPrefix("www.")
        if url {
            var excess = s.reduce(0) { $0 + ($1 == ")" ? 1 : $1 == "(" ? -1 : 0) }
            while let c = s.last {
                if c == ")", excess > 0 {
                    excess -= 1
                } else if c == ";", let r = s.range(of: #"&[a-zA-Z0-9]+;$"#, options: .regularExpression) {
                    s.removeSubrange(r)
                    continue
                } else if !"?!.:,;*_~\"'".contains(c) {
                    break
                }
                s.removeLast()
            }
            let host = (s.components(separatedBy: "://").last ?? s).prefix { $0 != "/" }
            guard !host.isEmpty, !host.split(separator: ".").suffix(2).contains(where: { $0.contains("_") }) else { return nil }
        } else if s.last == "-" || s.last == "_" {
            return nil
        }
        if s.hasPrefix("xmpp:"), bytes.dropFirst(s.utf8.count).first == 47 {
            s += bytes.dropFirst(s.utf8.count).prefix { $0 == 47 || $0 >= 65 && $0 <= 122 }.string
        }
        var target = s
        if s.lowercased().hasPrefix("www.") { target = "http://" + s } else if !url && !s.contains(":") { target = "mailto:" + s }
        return (.link(.init(url: target), label: [.text(s)]), s.utf8.count)
    }

    static let blockTags = Set("address article aside base basefont blockquote body caption center col colgroup dd details dialog dir div dl dt fieldset figcaption figure footer form frame frameset h1 h2 h3 h4 h5 h6 head header hr html iframe legend li link main menu menuitem nav noframes ol optgroup option p param search section source summary table tbody td tfoot th thead title tr track ul".split(separator: " ").map(String.init))
    // Empty terminator denotes an HTML block ended by a blank line.
    static func terminator(_ line: Bytes, interrupt: Bool) -> String? {
        let s = line.string
        if s.hasPrefix("<!--") { return "-->" }
        if s.hasPrefix("<?") { return "?>" }
        if s.hasPrefix("<![CDATA[") { return "]]>" }
        if s.hasPrefix("<!"), s.dropFirst(2).first?.isLetter == true { return ">" }
        let closing = s.hasPrefix("</")
        let name = s.dropFirst(closing ? 2 : 1).prefix { $0.isLetter || $0.isNumber }.lowercased()
        let tail = s.dropFirst(name.count + (closing ? 2 : 1))
        if tail.isEmpty || tail.first?.isWhitespace == true || tail.first == ">" || tail.hasPrefix("/>") {
            if !closing && ["style", "script", "pre", "textarea"].contains(name) { return "</" + name + ">" }
            if blockTags.contains(name) { return "" }
        }
        if !interrupt && match(html, s) == s { return "" }
        return nil
    }
}
