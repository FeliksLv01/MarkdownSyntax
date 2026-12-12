import Foundation

typealias Bytes = ArraySlice<UInt8>

extension Bytes {
    var string: String { String(decoding: self, as: UTF8.self) }
    var isBlank: Bool { isEmpty || ((last == 32 || last == 9) && trimmed.isEmpty) }
    var trimmed: Bytes {
        var s = self
        while s.first == 32 || s.first == 9 { s = s.dropFirst() }
        while s.last == 32 || s.last == 9 { s = s.dropLast() }
        return s
    }
    func begins(_ prefix: String) -> Bool { starts(with: prefix.utf8) }
    func ends(_ suffix: String) -> Bool { self.suffix(suffix.utf8.count).elementsEqual(suffix.utf8) }
}

extension Bytes {
    var normalized: Bytes {
        var result = [UInt8]()
        var indent = true
        var column = 0
        var previous: UInt8 = 0
        for byte in self {
            defer { previous = byte }
            if byte == 13 || byte == 10 {
                if !(byte == 10 && previous == 13) { result.append(10) }
                column = 0
                indent = true
            } else if byte == 9 && indent {
                let width = 4 - column % 4
                result += repeatElement(32, count: width)
                column += width
            } else {
                if ![32, 62, 42, 45, 43].contains(byte) { indent = false }
                if byte == 0 { result += "�".utf8 } else { result.append(byte) }
                column += 1
            }
        }
        return result[...]
    }
}
