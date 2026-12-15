enum ASCII {
    static let nul: UInt8 = 0
    static let tab: UInt8 = 9
    static let lf: UInt8 = 10
    static let vt: UInt8 = 11
    static let ff: UInt8 = 12
    static let cr: UInt8 = 13
    static let space: UInt8 = 32
    static let bang: UInt8 = 33 // !
    static let quote: UInt8 = 34 // "
    static let hash: UInt8 = 35 // #
    static let dollar: UInt8 = 36 // $
    static let amp: UInt8 = 38 // &
    static let apos: UInt8 = 39 // '
    static let lparen: UInt8 = 40 // (
    static let rparen: UInt8 = 41 // )
    static let star: UInt8 = 42 // *
    static let plus: UInt8 = 43 // +
    static let minus: UInt8 = 45 // -
    static let dot: UInt8 = 46 // .
    static let slash: UInt8 = 47 // /
    static let zero: UInt8 = 48 // 0
    static let nine: UInt8 = 57 // 9
    static let colon: UInt8 = 58 // :
    static let semi: UInt8 = 59 // ;
    static let lt: UInt8 = 60 // <
    static let eq: UInt8 = 61 // =
    static let gt: UInt8 = 62 // >
    static let at: UInt8 = 64 // @
    static let upperA: UInt8 = 65 // A
    static let upperX: UInt8 = 88 // X
    static let lbracket: UInt8 = 91 // [
    static let backslash: UInt8 = 92 // \
    static let rbracket: UInt8 = 93 // ]
    static let caret: UInt8 = 94 // ^
    static let underscore: UInt8 = 95 // _
    static let backtick: UInt8 = 96 // `
    static let lowerA: UInt8 = 97 // a
    static let lowerX: UInt8 = 120 // x
    static let lowerZ: UInt8 = 122 // z
    static let pipe: UInt8 = 124 // |
    static let tilde: UInt8 = 126 // ~
}

/// Non-owning, ARC-free UTF-8 byte slice backed by a contiguous buffer.
/// Preserves indices relative to `base` so streaming offsets and lookahead indices stay aligned.
struct Bytes: RandomAccessCollection {
    private nonisolated(unsafe) static let emptySentinel: UnsafePointer<UInt8> = {
        let p = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        p.initialize(to: 0)
        return UnsafePointer(p)
    }()

    let base: UnsafePointer<UInt8>
    let startIndex: Int
    let endIndex: Int

    @inline(__always)
    init(base: UnsafePointer<UInt8>, start: Int, end: Int) {
        self.base = base
        self.startIndex = start
        self.endIndex = end
    }

    @inline(__always)
    init(_ buffer: UnsafeBufferPointer<UInt8>) {
        if let addr = buffer.baseAddress {
            self.base = addr
            self.startIndex = 0
            self.endIndex = buffer.count
        } else {
            self.base = Self.emptySentinel
            self.startIndex = 0
            self.endIndex = 0
        }
    }

    @inline(__always)
    init(_ buffer: UnsafeBufferPointer<UInt8>, start: Int, end: Int) {
        if let addr = buffer.baseAddress {
            self.base = addr
            self.startIndex = start
            self.endIndex = end
        } else {
            self.base = Self.emptySentinel
            self.startIndex = 0
            self.endIndex = 0
        }
    }

    @inline(__always)
    var count: Int { endIndex - startIndex }

    @inline(__always)
    var isEmpty: Bool { startIndex == endIndex }

    @inline(__always)
    var first: UInt8? { startIndex < endIndex ? base[startIndex] : nil }

    @inline(__always)
    var last: UInt8? { startIndex < endIndex ? base[endIndex - 1] : nil }

    @inline(__always)
    var buffer: UnsafeBufferPointer<UInt8> {
        UnsafeBufferPointer(start: base.advanced(by: startIndex), count: endIndex - startIndex)
    }

    @inline(__always)
    subscript(index: Int) -> UInt8 { base[index] }

    @inline(__always)
    subscript(bounds: Range<Int>) -> Bytes {
        Bytes(base: base, start: bounds.lowerBound, end: bounds.upperBound)
    }

    @inline(__always)
    subscript(bounds: PartialRangeFrom<Int>) -> Bytes {
        Bytes(base: base, start: bounds.lowerBound, end: endIndex)
    }

    @inline(__always)
    subscript(bounds: PartialRangeUpTo<Int>) -> Bytes {
        Bytes(base: base, start: startIndex, end: bounds.upperBound)
    }

    @inline(__always)
    subscript(bounds: PartialRangeThrough<Int>) -> Bytes {
        Bytes(base: base, start: startIndex, end: bounds.upperBound + 1)
    }

    @inline(__always)
    subscript(bounds: ClosedRange<Int>) -> Bytes {
        Bytes(base: base, start: bounds.lowerBound, end: bounds.upperBound + 1)
    }

    @inline(__always)
    func dropFirst(_ k: Int = 1) -> Bytes {
        let next = startIndex + k
        return Bytes(base: base, start: next < endIndex ? next : endIndex, end: endIndex)
    }

    @inline(__always)
    func dropLast(_ k: Int = 1) -> Bytes {
        let next = endIndex - k
        return Bytes(base: base, start: startIndex, end: next > startIndex ? next : startIndex)
    }

    @inline(__always)
    func prefix(_ maxLength: Int) -> Bytes {
        let next = startIndex + maxLength
        return Bytes(base: base, start: startIndex, end: next < endIndex ? next : endIndex)
    }

    @inline(__always)
    func suffix(_ maxLength: Int) -> Bytes {
        let next = endIndex - maxLength
        return Bytes(base: base, start: next > startIndex ? next : startIndex, end: endIndex)
    }

    @inline(__always)
    func countPrefix(_ byte: UInt8) -> Int {
        var i = startIndex
        while i < endIndex && base[i] == byte { i += 1 }
        return i - startIndex
    }

    @inline(__always)
    func countSuffix(_ byte: UInt8) -> Int {
        var i = endIndex
        while i > startIndex && base[i - 1] == byte { i -= 1 }
        return endIndex - i
    }

    @inline(__always)
    func contains(_ byte: UInt8) -> Bool {
        var i = startIndex
        let end = endIndex
        let target = SIMD16<UInt8>(repeating: byte)
        while i + 16 <= end {
            let chunk = UnsafeRawPointer(base.advanced(by: i)).loadUnaligned(as: SIMD16<UInt8>.self)
            if any(chunk .== target) { return true }
            i += 16
        }
        while i < end {
            if base[i] == byte { return true }
            i += 1
        }
        return false
    }

    @inline(__always)
    func firstIndex(of byte: UInt8) -> Int? {
        var i = startIndex
        let end = endIndex
        let target = SIMD16<UInt8>(repeating: byte)
        while i + 16 <= end {
            let chunk = UnsafeRawPointer(base.advanced(by: i)).loadUnaligned(as: SIMD16<UInt8>.self)
            if any(chunk .== target) { break }
            i += 16
        }
        while i < end {
            if base[i] == byte { return i }
            i += 1
        }
        return nil
    }

    @inline(__always)
    var string: String {
        String(decoding: buffer, as: UTF8.self)
    }

    @inline(__always)
    var isBlank: Bool {
        if startIndex == endIndex { return true }
        let lastByte = base[endIndex - 1]
        if lastByte != ASCII.space && lastByte != ASCII.tab { return false }
        var i = startIndex
        while i < endIndex {
            let b = base[i]
            if b != ASCII.space && b != ASCII.tab { return false }
            i += 1
        }
        return true
    }

    @inline(__always)
    var trimmed: Bytes {
        var s = startIndex
        var e = endIndex
        while s < e && (base[s] == ASCII.space || base[s] == ASCII.tab) { s += 1 }
        while e > s && (base[e - 1] == ASCII.space || base[e - 1] == ASCII.tab) { e -= 1 }
        return Bytes(base: base, start: s, end: e)
    }

    @inline(__always)
    var hasFourSpaces: Bool {
        endIndex - startIndex >= 4
            && base[startIndex] == ASCII.space
            && base[startIndex + 1] == ASCII.space
            && base[startIndex + 2] == ASCII.space
            && base[startIndex + 3] == ASCII.space
    }

    @inline(__always)
    func begins(_ b0: UInt8, _ b1: UInt8) -> Bool {
        endIndex - startIndex >= 2 && base[startIndex] == b0 && base[startIndex + 1] == b1
    }

    @inline(__always)
    func begins(_ b0: UInt8, _ b1: UInt8, _ b2: UInt8) -> Bool {
        endIndex - startIndex >= 3 && base[startIndex] == b0 && base[startIndex + 1] == b1 && base[startIndex + 2] == b2
    }

    @inline(__always)
    func ends(_ b0: UInt8, _ b1: UInt8) -> Bool {
        endIndex - startIndex >= 2 && base[endIndex - 2] == b0 && base[endIndex - 1] == b1
    }

    @inline(__always)
    func begins(_ prefix: StaticString) -> Bool {
        let len = prefix.utf8CodeUnitCount
        guard endIndex - startIndex >= len else { return false }
        let ptr = prefix.utf8Start
        for k in 0 ..< len {
            if base[startIndex + k] != ptr[k] { return false }
        }
        return true
    }

    @inline(__always)
    func begins(_ prefix: String) -> Bool {
        let utf8 = prefix.utf8
        guard endIndex - startIndex >= utf8.count else { return false }
        var i = startIndex
        for b in utf8 {
            if base[i] != b { return false }
            i += 1
        }
        return true
    }

    @inline(__always)
    func ends(_ suffix: StaticString) -> Bool {
        let len = suffix.utf8CodeUnitCount
        guard endIndex - startIndex >= len else { return false }
        let ptr = suffix.utf8Start
        let offset = endIndex - len
        for k in 0 ..< len {
            if base[offset + k] != ptr[k] { return false }
        }
        return true
    }

    @inline(__always)
    func starts(with other: Bytes) -> Bool {
        let len = other.count
        guard endIndex - startIndex >= len else { return false }
        for k in 0 ..< len {
            if base[startIndex + k] != other.base[other.startIndex + k] { return false }
        }
        return true
    }

    @inline(__always)
    func append(to array: inout [UInt8]) {
        if startIndex < endIndex {
            array.append(contentsOf: buffer)
        }
    }

    @inline(__always)
    var hasTrailingUnescapedPipe: Bool {
        guard last == ASCII.pipe else { return false }
        return dropLast().countSuffix(ASCII.backslash) % 2 == 0
    }

    enum OffsetMapping {
        case none, lineEnds, bytes
    }

    // Treat structural tabs as columns for block recognition. Literal blocks
    // restore whole tabs after consuming any container and fence indentation.
    func normalized(offsets: OffsetMapping, expandIndent: Bool = true) -> (bytes: [UInt8], map: [Int]?, tabs: [Range<Int>], lineCount: Int) {
        let recordMap = offsets == .bytes
        var lineCount = 0
        var result = [UInt8]()
        var map = [Int]()
        var tabs = [Range<Int>]()
        result.reserveCapacity(count)
        if recordMap { map.reserveCapacity(count + 1) }
        var indent = expandIndent
        var column = 0
        var i = startIndex
        while i < endIndex {
            let byte = base[i]
            if byte == ASCII.cr || byte == ASCII.lf {
                result.append(ASCII.lf)
                if recordMap { map.append(i) }
                if byte == ASCII.cr && i + 1 < endIndex && base[i + 1] == ASCII.lf { i += 1 }
                if offsets == .lineEnds { map.append(i + 1) }
                lineCount += 1
                column = 0
                indent = expandIndent
            } else if byte == ASCII.tab && indent {
                let width = 4 - column % 4
                tabs.append(result.count ..< result.count + width)
                for _ in 0 ..< width {
                    result.append(ASCII.space)
                    if recordMap { map.append(i) }
                }
                column += width
            } else if byte == ASCII.nul {
                result.append(0xEF)
                result.append(0xBF)
                result.append(0xBD)
                if recordMap {
                    map.append(i)
                    map.append(i)
                    map.append(i)
                }
                indent = false
            } else {
                if indent {
                    // A tab may follow a quote or a bullet / ordered list marker.
                    if byte >= ASCII.zero && byte <= ASCII.nine {
                        let begin = i
                        while i < endIndex && base[i] >= ASCII.zero && base[i] <= ASCII.nine {
                            result.append(base[i])
                            if recordMap { map.append(i) }
                            i += 1
                        }
                        column += i - begin
                        guard i - begin <= 9, i + 1 < endIndex,
                            base[i] == ASCII.dot || base[i] == ASCII.rparen,
                            base[i + 1] == ASCII.space || base[i + 1] == ASCII.tab
                        else {
                            indent = false
                            continue
                        }
                    } else if byte == ASCII.star || byte == ASCII.minus || byte == ASCII.plus {
                        // A run such as "++" is prose. Thematic breaks accept raw tabs.
                        indent = i + 1 < endIndex && (base[i + 1] == ASCII.space || base[i + 1] == ASCII.tab)
                    } else if byte != ASCII.space && byte != ASCII.gt {
                        indent = false
                    }
                    column += 1
                }
                result.append(base[i])
                if recordMap { map.append(i) }
            }
            i += 1
        }
        if recordMap { map.append(endIndex) }
        if !result.isEmpty && result.last != ASCII.lf { lineCount += 1 }
        return (result, offsets == .none ? nil : map, tabs, lineCount)
    }
}
