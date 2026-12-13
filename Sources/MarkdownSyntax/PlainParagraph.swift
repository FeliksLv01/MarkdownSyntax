/// An open, single-line paragraph without inline markup. Keep trailing spaces
/// out of the snapshot but preserve them for a subsequent hard line break.
struct PlainParagraph: Sendable {
    private var text = ""
    private var spaces = 0

    mutating func append(_ delta: String) -> String? {
        if text.isEmpty {
            // Exclude indentation, ordered lists and all block openers.
            guard let first = delta.utf8.first, first >= 65 else { return nil }
        }
        var previous = spaces == 0 ? text.utf8.last : 32
        var trailing = spaces
        for byte in delta.utf8 {
            switch byte {
            case 0, 9, 10, 13: return nil
            case 45, 46:
                // Smart dashes and ellipses can span chunks.
                if previous == byte { return nil }
            default:
                if InlineParser.markers[Int(byte)] { return nil }
            }
            trailing = byte == 32 ? trailing + 1 : 0
            previous = byte
        }
        if trailing < delta.utf8.count {
            if spaces > 0 { text += String(repeating: " ", count: spaces) }
            if trailing == 0 {
                text += delta
            } else {
                text += String(decoding: delta.utf8.dropLast(trailing), as: UTF8.self)
            }
        }
        spaces = trailing
        return text
    }

    mutating func drain(into source: inout [UInt8]) {
        guard !text.isEmpty else { return }
        source.append(contentsOf: text.utf8)
        source.append(contentsOf: repeatElement(32, count: spaces))
        self = PlainParagraph()
    }
}
