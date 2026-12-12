import Foundation

typealias Bytes = ArraySlice<UInt8>

extension Bytes {
    var string: String { String(decoding: self, as: UTF8.self) }
    var trimmed: Bytes {
        var s = self
        while s.first == 32 || s.first == 9 { s = s.dropFirst() }
        while s.last == 32 || s.last == 9 { s = s.dropLast() }
        return s
    }
    func begins(_ prefix: String) -> Bool { starts(with: prefix.utf8) }
    func ends(_ suffix: String) -> Bool { self.suffix(suffix.utf8.count).elementsEqual(suffix.utf8) }
}
