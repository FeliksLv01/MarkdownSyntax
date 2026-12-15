enum HTMLBlockEnd {
    case blankLine
    case literal(StaticString)
}

extension Bytes {
    func entity() -> (String, Int)? {
        guard first == ASCII.amp, let semi = prefix(34).firstIndex(of: ASCII.semi) else { return nil }
        let key = self[(startIndex + 1) ..< semi]
        let size = semi - startIndex + 1
        guard !key.isEmpty else { return nil }
        if key[key.startIndex] == ASCII.hash {
            let body = key.dropFirst()
            guard let b0 = body.first else { return nil }
            let hex = b0 == ASCII.lowerX || b0 == ASCII.upperX
            let digits = hex ? body.dropFirst() : body
            guard !digits.isEmpty && digits.count <= 8 else { return nil }
            var value: UInt32 = 0
            var idx = digits.startIndex
            let end = digits.endIndex
            if hex {
                while idx < end {
                    let c = digits[idx]
                    let d: UInt32
                    if c >= ASCII.zero && c <= ASCII.nine {
                        d = UInt32(c - ASCII.zero)
                    } else if c >= ASCII.lowerA && c <= 102 {
                        d = UInt32(c - ASCII.lowerA + 10)
                    } else if c >= ASCII.upperA && c <= 70 {
                        d = UInt32(c - ASCII.upperA + 10)
                    } else {
                        return nil
                    }
                    value = (value &<< 4) | d
                    idx += 1
                }
            } else {
                while idx < end {
                    let c = digits[idx]
                    guard c >= ASCII.zero && c <= ASCII.nine else { return nil }
                    value = value &* 10 &+ UInt32(c - ASCII.zero)
                    idx += 1
                }
            }
            return (String(UnicodeScalar(value == 0 ? 0xFFFD : value) ?? "\u{FFFD}"), size)
        }
        // Fast path for the most common HTML named entities (zero String allocation).
        switch key.count {
        case 2:
            if key[key.startIndex] == 108 && key[key.startIndex + 1] == 116 { return ("<", size) } // lt
            if key[key.startIndex] == 103 && key[key.startIndex + 1] == 116 { return (">", size) } // gt
        case 3:
            if key[key.startIndex] == 97 && key[key.startIndex + 1] == 109 && key[key.startIndex + 2] == 112 {
                return ("&", size) // amp
            }
        case 4:
            let b0 = key[key.startIndex]
            let b1 = key[key.startIndex + 1]
            let b2 = key[key.startIndex + 2]
            let b3 = key[key.startIndex + 3]
            if b0 == 113 && b1 == 117 && b2 == 111 && b3 == 116 { return ("\"", size) } // quot
            if b0 == 97 && b1 == 112 && b2 == 111 && b3 == 115 { return ("'", size) } // apos
            if b0 == 110 && b1 == 98 && b2 == 115 && b3 == 112 { return ("\u{00A0}", size) } // nbsp
        default:
            break
        }
        return lookupNamedReference(key).map { ($0, size) }
    }

    var unescaped: String {
        if !contains(ASCII.amp) && !contains(ASCII.backslash) { return string }
        var i = startIndex
        let end = endIndex
        var bytes = [UInt8]()
        bytes.reserveCapacity(count)
        while i < end {
            let b = self[i]
            if b == ASCII.amp, let (value, n) = self[i...].entity() {
                bytes.append(contentsOf: value.utf8)
                i += n
                continue
            }
            if b == ASCII.backslash && i + 1 < end && self[i + 1].asciiPunctuation { i += 1 }
            bytes.append(self[i])
            i += 1
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}

extension UInt8 {
    @inline(__always)
    var asciiPunctuation: Bool {
        (self >= 33 && self <= 47) || (self >= 58 && self <= 64)
            || (self >= 91 && self <= 96) || (self >= 123 && self <= 126)
    }

    @inline(__always)
    var isASCIIAlpha: Bool {
        let lower = self | 32
        return lower >= ASCII.lowerA && lower <= ASCII.lowerZ
    }

    @inline(__always)
    var isASCIIDigit: Bool {
        self >= ASCII.zero && self <= ASCII.nine
    }

    @inline(__always)
    var isASCIIAlnum: Bool {
        isASCIIAlpha || isASCIIDigit
    }

    @inline(__always)
    var isHTMLSpace: Bool {
        self == ASCII.space || self == ASCII.tab || self == ASCII.lf || self == ASCII.cr || self == ASCII.ff || self == ASCII.vt
    }
}

/// Multiple word boundaries (e.g. slashes) can occur inside one token.
/// Scan to the end once and give the scanner only the relevant UTF-8 slice.
struct AutolinkScanner {
    private var end = 0
    private var lastAt = -1

    mutating func token(_ input: Bytes, at i: Int) -> Bytes? {
        if i >= end {
            end = i
            let limit = input.endIndex
            let base = input.base
            while end < limit {
                let byte = base[end]
                if byte == ASCII.space || byte == ASCII.lt || (byte >= ASCII.tab && byte <= ASCII.cr) { break }
                if byte == ASCII.at { lastAt = end }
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
            default:
                return nil
            }
        }
        return input[i ..< end]
    }
}

enum HTML {
    static func angle(_ bytes: Bytes) -> (MarkdownInline, Int)? {
        let count = bytes.count
        guard count >= 3 else { return nil }
        let base = bytes.base
        let start = bytes.startIndex
        let end = bytes.endIndex
        guard base[start] == ASCII.lt else { return nil }
        let second = base[start + 1]
        if second == ASCII.bang || second == 63 { // '!' or '?'
            guard let len = matchSpecial(bytes) else { return nil }
            return (.html(bytes.prefix(len).string), len)
        }
        if second == ASCII.slash {
            guard let len = matchClosingTag(bytes) else { return nil }
            return (.html(bytes.prefix(len).string), len)
        }
        // Single-pass fast check for simple `<tag>` / `<tag ...>` vs `<uri:...>` / `<email@...>`.
        if second.isASCIIAlpha {
            var i = start + 2
            while i < end {
                let b = base[i]
                if b.isASCIIAlnum || b == ASCII.minus {
                    i += 1
                } else {
                    break
                }
            }
            if i < end {
                let next = base[i]
                if next == ASCII.gt {
                    let len = (i + 1) - start
                    return (.html(Bytes(base: base, start: start, end: i + 1).string), len)
                }
                if next == ASCII.colon {
                    if let len = matchURI(bytes) {
                        let label = Bytes(base: base, start: start + 1, end: start + len - 1).string
                        return (.link(.init(url: label), label: [.text(label)]), len)
                    }
                    return nil
                }
                if next == ASCII.slash || next.isHTMLSpace {
                    if let len = matchOpeningTag(bytes) {
                        return (.html(Bytes(base: base, start: start, end: start + len).string), len)
                    }
                    return nil
                }
            }
        }
        if let len = matchURI(bytes) {
            let label = Bytes(base: base, start: start + 1, end: start + len - 1).string
            return (.link(.init(url: label), label: [.text(label)]), len)
        }
        if let len = matchEmail(bytes) {
            let label = Bytes(base: base, start: start + 1, end: start + len - 1).string
            return (.link(.init(url: "mailto:" + label), label: [.text(label)]), len)
        }
        return nil
    }

    // MARK: - Byte-level HTML / Autolink matchers

    /// Matches `<!--(?:-?>|[\s\S]*?-->)`, `<?...?>`, `<![CDATA[...]]>`, `<![A-Za-z]+[^>]*>`.
    private static func matchSpecial(_ bytes: Bytes) -> Int? {
        let base = bytes.base
        let start = bytes.startIndex
        let end = bytes.endIndex
        let count = end - start
        if bytes.begins("<!--") {
            var i = start + 4
            if i < end && base[i] == ASCII.gt { return 5 }
            if i + 1 < end && base[i] == ASCII.minus && base[i + 1] == ASCII.gt { return 6 }
            while i + 2 < end {
                if base[i] == ASCII.minus && base[i + 1] == ASCII.minus && base[i + 2] == ASCII.gt {
                    return (i + 3) - start
                }
                i += 1
            }
            return nil
        }
        if bytes.begins(ASCII.lt, 63) { // "<?"
            var i = start + 2
            while i + 1 < end {
                if base[i] == 63 && base[i + 1] == ASCII.gt { return (i + 2) - start }
                i += 1
            }
            return nil
        }
        if bytes.begins("<![CDATA[") {
            var i = start + 9
            while i + 2 < end {
                if base[i] == ASCII.rbracket && base[i + 1] == ASCII.rbracket && base[i + 2] == ASCII.gt {
                    return (i + 3) - start
                }
                i += 1
            }
            return nil
        }
        if count >= 4 && base[start + 1] == ASCII.bang && base[start + 2].isASCIIAlpha {
            var i = start + 3
            while i < end && base[i].isASCIIAlpha { i += 1 }
            while i < end {
                if base[i] == ASCII.gt { return (i + 1) - start }
                i += 1
            }
        }
        return nil
    }

    /// Matches `</[a-zA-Z][a-zA-Z0-9-]*\s*>`.
    private static func matchClosingTag(_ bytes: Bytes) -> Int? {
        let base = bytes.base
        let start = bytes.startIndex
        let end = bytes.endIndex
        guard end - start >= 4, base[start + 2].isASCIIAlpha else { return nil }
        var i = start + 3
        while i < end {
            let b = base[i]
            if b.isASCIIAlnum || b == ASCII.minus {
                i += 1
            } else {
                break
            }
        }
        while i < end && base[i].isHTMLSpace { i += 1 }
        guard i < end && base[i] == ASCII.gt else { return nil }
        return (i + 1) - start
    }

    /// Matches `<[a-zA-Z][a-zA-Z0-9-]*(?:\s+[a-zA-Z_:][a-zA-Z0-9_.:-]*(?:\s*=\s*(?:[^\s"'=<>`]+|'[^']*'|"[^"]*"))?)*\s*/?>`.
    private static func matchOpeningTag(_ bytes: Bytes) -> Int? {
        let base = bytes.base
        let start = bytes.startIndex
        let end = bytes.endIndex
        guard end - start >= 3, base[start + 1].isASCIIAlpha else { return nil }
        var i = start + 2
        while i < end {
            let b = base[i]
            if b.isASCIIAlnum || b == ASCII.minus {
                i += 1
            } else {
                break
            }
        }
        while i < end {
            let wsStart = i
            while i < end && base[i].isHTMLSpace { i += 1 }
            guard i < end else { return nil }
            let b = base[i]
            if b == ASCII.gt { return (i + 1) - start }
            if b == ASCII.slash {
                guard i + 1 < end && base[i + 1] == ASCII.gt else { return nil }
                return (i + 2) - start
            }
            // Attribute must be preceded by at least one whitespace character.
            guard i > wsStart else { return nil }
            guard b.isASCIIAlpha || b == ASCII.underscore || b == ASCII.colon else { return nil }
            i += 1
            while i < end {
                let c = base[i]
                if c.isASCIIAlnum || c == ASCII.underscore || c == ASCII.dot || c == ASCII.colon || c == ASCII.minus {
                    i += 1
                } else {
                    break
                }
            }
            let afterName = i
            while i < end && base[i].isHTMLSpace { i += 1 }
            if i < end && base[i] == ASCII.eq {
                i += 1
                while i < end && base[i].isHTMLSpace { i += 1 }
                guard i < end else { return nil }
                let quote = base[i]
                if quote == ASCII.apos || quote == ASCII.quote {
                    i += 1
                    while i < end && base[i] != quote { i += 1 }
                    guard i < end else { return nil }
                    i += 1
                } else {
                    let valStart = i
                    while i < end {
                        let c = base[i]
                        if c.isHTMLSpace || c == ASCII.quote || c == ASCII.apos || c == ASCII.eq
                            || c == ASCII.lt || c == ASCII.gt || c == ASCII.backtick
                        {
                            break
                        }
                        i += 1
                    }
                    guard i > valStart else { return nil }
                }
            } else {
                i = afterName
            }
        }
        return nil
    }

    /// Matches `<[A-Za-z][a-zA-Z0-9+.-]{1,31}:[^\x00-\x20<>]*>`.
    private static func matchURI(_ bytes: Bytes) -> Int? {
        let base = bytes.base
        let start = bytes.startIndex
        let end = bytes.endIndex
        guard end - start >= 4, base[start + 1].isASCIIAlpha else { return nil }
        var i = start + 2
        let schemeLimit = min(end, start + 33)
        while i < schemeLimit {
            let b = base[i]
            if b.isASCIIAlnum || b == ASCII.plus || b == ASCII.dot || b == ASCII.minus {
                i += 1
            } else {
                break
            }
        }
        let schemeLen = i - (start + 1)
        guard schemeLen >= 2 && schemeLen <= 32, i < end && base[i] == ASCII.colon else { return nil }
        i += 1
        while i < end {
            let b = base[i]
            if b == ASCII.gt { return (i + 1) - start }
            if b <= ASCII.space || b == ASCII.lt { return nil }
            i += 1
        }
        return nil
    }

    @inline(__always)
    private static func isEmailLocalByte(_ b: UInt8) -> Bool {
        if b.isASCIIAlnum { return true }
        switch b {
        case 33, 35, 36, 37, 38, 39, 42, 43, 45, 46, 47, 61, 63, 94, 95, 96, 123, 124, 125, 126:
            return true
        default:
            return false
        }
    }

    /// Matches `<local@label(.label)*>`.
    private static func matchEmail(_ bytes: Bytes) -> Int? {
        let base = bytes.base
        let start = bytes.startIndex
        let end = bytes.endIndex
        var i = start + 1
        while i < end && isEmailLocalByte(base[i]) { i += 1 }
        guard i > start + 1, i < end && base[i] == ASCII.at else { return nil }
        i += 1
        while true {
            guard i < end && base[i].isASCIIAlnum else { return nil }
            let labelStart = i
            i += 1
            while i < end && (base[i].isASCIIAlnum || base[i] == ASCII.minus) { i += 1 }
            let labelLen = i - labelStart
            guard labelLen <= 63 && base[i - 1] != ASCII.minus else { return nil }
            if i < end && base[i] == ASCII.dot {
                i += 1
                continue
            }
            guard i < end && base[i] == ASCII.gt else { return nil }
            return (i + 1) - start
        }
    }

    // MARK: - Bare GFM autolinks

    @inline(__always)
    private static func hasCaseInsensitivePrefix(_ bytes: Bytes, _ prefix: StaticString) -> Bool {
        let len = prefix.utf8CodeUnitCount
        guard bytes.count >= len else { return false }
        let base = bytes.base
        let start = bytes.startIndex
        let ptr = prefix.utf8Start
        for k in 0 ..< len {
            var b = base[start + k]
            if b >= 65 && b <= 90 { b |= 32 }
            if b != ptr[k] { return false }
        }
        return true
    }

    @inline(__always)
    private static func isBareEmailLocal(_ b: UInt8) -> Bool {
        b.isASCIIAlnum || b == ASCII.underscore || b == ASCII.dot || b == ASCII.plus || b == ASCII.minus
    }

    @inline(__always)
    private static func isBareEmailHost(_ b: UInt8) -> Bool {
        b.isASCIIAlnum || b == ASCII.underscore || b == ASCII.minus
    }

    static func autolink(_ bytes: Bytes) -> (MarkdownInline, Int)? {
        let base = bytes.base
        let start = bytes.startIndex
        let end = bytes.endIndex
        let isHTTP = hasCaseInsensitivePrefix(bytes, "http://") || hasCaseInsensitivePrefix(bytes, "https://")
        let isFTP = !isHTTP && hasCaseInsensitivePrefix(bytes, "ftp://")
        let isWWW = !isHTTP && !isFTP && hasCaseInsensitivePrefix(bytes, "www.")
        let isURL = isHTTP || isFTP || isWWW

        var matchEnd = start
        if isURL {
            let prefixLen = isHTTP ? (bytes[start + 4] | 32 == 115 ? 8 : 7) : (isFTP ? 6 : 4)
            guard bytes.count > prefixLen else { return nil }
            matchEnd = start + prefixLen
            while matchEnd < end {
                let b = base[matchEnd]
                if b.isHTMLSpace || b == ASCII.lt { break }
                matchEnd += 1
            }
            guard matchEnd > start + prefixLen else { return nil }
        } else {
            var i = start
            if hasCaseInsensitivePrefix(bytes, "mailto:") {
                i += 7
            } else if hasCaseInsensitivePrefix(bytes, "xmpp:") {
                i += 5
            }
            let localStart = i
            while i < end && isBareEmailLocal(base[i]) { i += 1 }
            guard i > localStart, i < end && base[i] == ASCII.at else { return nil }
            i += 1
            let hostStart = i
            while i < end && isBareEmailHost(base[i]) { i += 1 }
            guard i > hostStart else { return nil }
            var dotCount = 0
            while i < end && base[i] == ASCII.dot {
                let segStart = i + 1
                var j = segStart
                while j < end && isBareEmailHost(base[j]) { j += 1 }
                guard j > segStart else { break }
                dotCount += 1
                i = j
            }
            guard dotCount > 0 else { return nil }
            matchEnd = i
        }

        if isURL {
            var excess = 0
            var k = start
            while k < matchEnd {
                if base[k] == ASCII.rparen { excess += 1 } else if base[k] == ASCII.lparen { excess -= 1 }
                k += 1
            }
            while matchEnd > start {
                let c = base[matchEnd - 1]
                if c == ASCII.rparen && excess > 0 {
                    excess -= 1
                    matchEnd -= 1
                } else if c == ASCII.semi {
                    var j = matchEnd - 2
                    while j >= start && base[j].isASCIIAlnum { j -= 1 }
                    if j >= start && base[j] == ASCII.amp && j < matchEnd - 2 {
                        matchEnd = j
                        continue
                    }
                    matchEnd -= 1
                } else if c == 63 || c == ASCII.bang || c == ASCII.dot || c == ASCII.colon
                    || c == 44 || c == ASCII.star || c == ASCII.underscore || c == ASCII.tilde
                    || c == ASCII.quote || c == ASCII.apos
                {
                    matchEnd -= 1
                } else {
                    break
                }
            }
            // Validate host: non-empty and last two dot-separated segments cannot contain '_'.
            var hostStart = start
            if isHTTP { hostStart = start + (bytes[start + 4] | 32 == 115 ? 8 : 7) } else if isFTP { hostStart = start + 6 }
            var hostEnd = hostStart
            while hostEnd < matchEnd && base[hostEnd] != ASCII.slash { hostEnd += 1 }
            guard hostEnd > hostStart else { return nil }
            // Check last two segments of host for '_'
            var segs = 0
            var p = hostEnd
            while p > hostStart {
                p -= 1
                if base[p] == ASCII.dot {
                    segs += 1
                    if segs == 2 { break }
                } else if base[p] == ASCII.underscore {
                    return nil
                }
            }
        } else {
            let last = base[matchEnd - 1]
            if last == ASCII.minus || last == ASCII.underscore { return nil }
        }

        if hasCaseInsensitivePrefix(bytes, "xmpp:"), matchEnd < end && base[matchEnd] == ASCII.slash {
            while matchEnd < end {
                let b = base[matchEnd]
                if b == ASCII.slash || (b >= ASCII.upperA && b <= ASCII.lowerZ) {
                    matchEnd += 1
                } else {
                    break
                }
            }
        }

        let matched = Bytes(base: base, start: start, end: matchEnd)
        let label = matched.string
        let target: String
        if isWWW {
            target = "http://" + label
        } else if !isURL && !matched.contains(ASCII.colon) {
            target = "mailto:" + label
        } else {
            target = label
        }
        return (.link(.init(url: target), label: [.text(label)]), matched.count)
    }

    // MARK: - HTML block start / terminator

    private static let blockTags: Set<String> = [
        "address", "article", "aside", "base", "basefont", "blockquote", "body", "caption", "center",
        "col", "colgroup", "dd", "details", "dialog", "dir", "div", "dl", "dt", "fieldset", "figcaption",
        "figure", "footer", "form", "frame", "frameset", "h1", "h2", "h3", "h4", "h5", "h6", "head",
        "header", "hr", "html", "iframe", "legend", "li", "link", "main", "menu", "menuitem", "nav",
        "noframes", "ol", "optgroup", "option", "p", "param", "search", "section", "source", "summary",
        "table", "tbody", "td", "tfoot", "th", "thead", "title", "tr", "track", "ul"
    ]

    static func terminator(_ line: Bytes, interrupt: Bool) -> HTMLBlockEnd? {
        guard line.count >= 2 && line[line.startIndex] == ASCII.lt else { return nil }
        if line.begins("<!--") { return .literal("-->") }
        if line.begins(ASCII.lt, 63) { return .literal("?>") }
        if line.begins("<![CDATA[") { return .literal("]]>") }
        if line.count >= 3 && line[line.startIndex + 1] == ASCII.bang && line[line.startIndex + 2].isASCIIAlpha {
            return .literal(">")
        }
        let closing = line[line.startIndex + 1] == ASCII.slash
        let nameStart = line.startIndex + (closing ? 2 : 1)
        var i = nameStart
        let end = line.endIndex
        let base = line.base
        while i < end && base[i].isASCIIAlnum { i += 1 }
        let nameLen = i - nameStart
        if nameLen > 0 {
            let tail = line[i...]
            if tail.isEmpty || tail[tail.startIndex].isHTMLSpace || tail[tail.startIndex] == ASCII.gt
                || tail.begins(ASCII.slash, ASCII.gt)
            {
                if !closing {
                    let nameSlice = Bytes(base: base, start: nameStart, end: i)
                    if nameLen == 3 && hasCaseInsensitivePrefix(nameSlice, "pre") { return .literal("</pre>") }
                    if nameLen == 5 && hasCaseInsensitivePrefix(nameSlice, "style") { return .literal("</style>") }
                    if nameLen == 6 && hasCaseInsensitivePrefix(nameSlice, "script") { return .literal("</script>") }
                    if nameLen == 8 && hasCaseInsensitivePrefix(nameSlice, "textarea") { return .literal("</textarea>") }
                }
                if nameLen <= 10 {
                    var lower = [UInt8](repeating: 0, count: nameLen)
                    for k in 0 ..< nameLen {
                        let b = base[nameStart + k]
                        lower[k] = (b >= 65 && b <= 90) ? (b | 32) : b
                    }
                    if blockTags.contains(String(decoding: lower, as: UTF8.self)) {
                        return .blankLine
                    }
                }
            }
        }
        if !interrupt {
            let matchedLen = closing ? matchClosingTag(line) : matchOpeningTag(line)
            if matchedLen == line.count { return .blankLine }
        }
        return nil
    }
}

// FNV-1a with linear probing. Comparing the original name handles collisions
// without constructing a String for every candidate or building a dictionary.
private func lookupNamedReference(_ key: Bytes) -> String? {
    guard key.count >= 2 else { return nil }
    var hash: UInt32 = 2166136261
    for i in key.startIndex ..< key.endIndex {
        let byte = key[i]
        guard byte.isASCIIAlpha || (byte >= ASCII.zero && byte <= ASCII.nine) else { return nil }
        hash = (hash ^ UInt32(byte)) &* 16777619
    }
    let mask = namedReferenceOffsets.count - 1
    var slot = Int(hash) & mask
    let table = packedNamedReferences.utf8Start
    while namedReferenceOffsets[slot] != 0 {
        let entry = table.advanced(by: Int(namedReferenceOffsets[slot]) - 1)
        var length = 0
        while length < key.count && entry[length] == key[key.startIndex + length] { length += 1 }
        if length == key.count && entry[length] == ASCII.space {
            let value = entry.advanced(by: length + 1)
            var count = 0
            while value[count] != ASCII.nul { count += 1 }
            return String(decoding: UnsafeBufferPointer(start: value, count: count), as: UTF8.self)
        }
        slot = (slot + 1) & mask
    }
    return nil
}
