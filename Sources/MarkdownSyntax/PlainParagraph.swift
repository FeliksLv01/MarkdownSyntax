/// An open, single-line paragraph without inline markup. Keep trailing spaces
/// out of the snapshot but preserve them for a subsequent hard line break.
struct PlainParagraph: Sendable {
    private var text = ""
    private var spaces = 0

    mutating func append(_ delta: String) -> String? {
        if text.isEmpty {
            // Exclude indentation, ordered lists and all block openers.
            guard let first = delta.utf8.first, first >= ASCII.upperA else { return nil }
        }
        var previous = spaces == 0 ? text.utf8.last : ASCII.space
        var trailing = spaces
        for byte in delta.utf8 {
            switch byte {
            case ASCII.nul, ASCII.tab, ASCII.lf, ASCII.cr: return nil
            case ASCII.minus, ASCII.dot:
                // Smart dashes and ellipses can span chunks.
                if previous == byte { return nil }
            default:
                if InlineParser.isMarker(byte) { return nil }
            }
            trailing = byte == ASCII.space ? trailing + 1 : 0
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
