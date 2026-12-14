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

    /// Normalize CRLF/CR line endings, leading structural tabs, and NUL bytes.
    func normalizedBytes() -> [UInt8] {
        var result = [UInt8]()
        result.reserveCapacity(count)
        var indent = true
        var column = 0
        var previous: UInt8 = 0
        var i = startIndex
        while i < endIndex {
            let byte = base[i]
            if byte == ASCII.cr || byte == ASCII.lf {
                if !(byte == ASCII.lf && previous == ASCII.cr) { result.append(ASCII.lf) }
                column = 0
                indent = true
            } else if byte == ASCII.tab && indent {
                let width = 4 - column % 4
                for _ in 0 ..< width { result.append(ASCII.space) }
                column += width
            } else {
                if byte != ASCII.space && byte != ASCII.gt && byte != ASCII.star && byte != ASCII.minus && byte != ASCII.plus {
                    indent = false
                }
                if byte == ASCII.nul {
                    result.append(0xEF)
                    result.append(0xBF)
                    result.append(0xBD)
                } else {
                    result.append(byte)
                }
                column += 1
            }
            previous = byte
            i += 1
        }
        return result
    }

    /// Normalize bytes while recording a `normalizedIndex -> originalUTF8Offset` table
    /// (plus a trailing sentinel for `endIndex`). Only used when `.sourceRanges` is enabled.
    func normalizedBytesWithMap() -> ([UInt8], [Int]) {
        var result = [UInt8]()
        var map = [Int]()
        result.reserveCapacity(count)
        map.reserveCapacity(count + 1)
        var indent = true
        var column = 0
        var previous: UInt8 = 0
        var i = startIndex
        while i < endIndex {
            let byte = base[i]
            if byte == ASCII.cr || byte == ASCII.lf {
                if !(byte == ASCII.lf && previous == ASCII.cr) {
                    result.append(ASCII.lf)
                    map.append(i)
                }
                column = 0
                indent = true
            } else if byte == ASCII.tab && indent {
                let width = 4 - column % 4
                for _ in 0 ..< width {
                    result.append(ASCII.space)
                    map.append(i)
                }
                column += width
            } else {
                if byte != ASCII.space && byte != ASCII.gt && byte != ASCII.star && byte != ASCII.minus && byte != ASCII.plus {
                    indent = false
                }
                if byte == ASCII.nul {
                    result.append(0xEF)
                    map.append(i)
                    result.append(0xBF)
                    map.append(i)
                    result.append(0xBD)
                    map.append(i)
                } else {
                    result.append(byte)
                    map.append(i)
                }
                column += 1
            }
            previous = byte
            i += 1
        }
        map.append(endIndex)
        return (result, map)
    }
}

/// Keeps rare synthetic byte buffers (e.g. lazy blockquote continuations starting with `=`)
/// alive for the duration of a single `BlockReader.read` call.
final class OwnedByteBuffer {
    let storage: UnsafeMutableBufferPointer<UInt8>

    init(prefix: [UInt8], copying slice: Bytes) {
        let total = prefix.count + slice.count
        storage = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: total)
        for k in 0 ..< prefix.count { storage[k] = prefix[k] }
        if slice.count > 0 {
            storage.baseAddress!.advanced(by: prefix.count).initialize(from: slice.base.advanced(by: slice.startIndex), count: slice.count)
        }
    }

    var bytes: Bytes { Bytes(UnsafeBufferPointer(storage)) }

    deinit { storage.deallocate() }
}
