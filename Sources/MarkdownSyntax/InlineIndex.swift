/// Index bracket pairs and equal-width backtick runs once on long lines.
/// Unmatched openers should not repeatedly scan the remaining input.
struct InlineIndex {
    private var ahead = [Int: Int]()
    private var brackets = [Int: Int]()
    private let indexed: Bool
    let hasAngles: Bool
    let hasAutoLink: Bool

    init(_ input: Bytes, options: MarkdownOptions) {
        indexed = input.count > 1024
        hasAngles = input.contains(62)
        hasAutoLink = options.contains(.autolinks) && (input.contains(64) || input.contains(58) || input.contains(46))
        guard indexed else { return }
        var last = [Int: Int]()
        var i = input.startIndex
        while i < input.endIndex {
            if input[i] == 96 {
                let count = input[i...].prefix { $0 == 96 }.count
                if let previous = last[count] { ahead[previous] = i }
                last[count] = i
                i += count
            } else {
                i += 1
            }
        }
        guard input.contains(91), input.contains(93) else { return }
        var stack = [Int]()
        i = input.startIndex
        while i < input.endIndex {
            switch input[i] {
            case 92:
                i += 2
                continue
            case 91: stack.append(i)
            case 93: if let open = stack.popLast() { brackets[open] = i }
            case 96:
                if let close = ahead[i] { i = close }
                i += input[i...].prefix { $0 == 96 }.count
                continue
            case 60:
                if hasAngles, let (_, length) = HTML.angle(input[i...]) {
                    i += length
                    continue
                }
            default: break
            }
            i += 1
        }
    }

    func codeEnd(_ input: Bytes, at i: Int, width: Int) -> Int? {
        indexed ? ahead[i] : input[(i + width)...].codeEnd(width: width)
    }

    func bracket(_ input: Bytes, after i: Int) -> Int? {
        indexed ? brackets[i - 1] : input[i...].closingBracket()
    }
}
