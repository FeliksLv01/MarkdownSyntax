/// Index bracket pairs and equal-width backtick runs once on non-trivial lines.
/// Unmatched openers should not repeatedly scan the remaining input.
struct InlineIndex {
    private var ahead = [Int: Int]()
    private var brackets = [Int: Int]()
    private(set) var postOrderOpens = [Int]()
    private(set) var maxBracketDepth = 0
    let indexed: Bool

    init(_ input: Bytes) {
        // Ordinary short paragraphs are cheaper to scan directly. A dense
        // sequence of brackets can reach the nesting limit even on one line.
        var dense = false
        if input.count > 64 && input.count <= 1024 {
            var count = 0
            for i in input.startIndex ..< input.endIndex where input[i] == ASCII.lbracket {
                count += 1
                if count == 8 {
                    dense = true
                    break
                }
            }
        }
        indexed = input.count > 1024 || dense
        guard indexed else { return }
        var last = [Int: Int]()
        var i = input.startIndex
        let end = input.endIndex
        while i < end {
            if input[i] == ASCII.backtick {
                let count = input[i...].countPrefix(ASCII.backtick)
                if let previous = last[count] { ahead[previous] = i }
                last[count] = i
                i += count
            } else {
                i += 1
            }
        }
        guard input.contains(ASCII.lbracket), input.contains(ASCII.rbracket) else { return }
        let hasAngles = input.contains(ASCII.gt)
        var stack = [Int]()
        i = input.startIndex
        while i < end {
            switch input[i] {
            case ASCII.backslash:
                i += 2
                continue
            case ASCII.lbracket:
                stack.append(i)
                if stack.count > maxBracketDepth { maxBracketDepth = stack.count }
            case ASCII.rbracket:
                if let open = stack.popLast() {
                    brackets[open] = i
                    postOrderOpens.append(open)
                }
            case ASCII.backtick:
                let width = input[i...].countPrefix(ASCII.backtick)
                let close = ahead[i] ?? ((i > input.startIndex && input[i - 1] == ASCII.backtick) ? input[(i + width)...].codeEnd(width: width) : nil)
                if let close {
                    i = close + width
                } else {
                    i += width
                }
                continue
            case ASCII.lt:
                if hasAngles, let (_, length) = HTML.angle(input[i...]) {
                    i += length
                    continue
                }
            default:
                break
            }
            i += 1
        }
    }

    func codeEnd(_ input: Bytes, at i: Int, width: Int) -> Int? {
        if !indexed { return input[(i + width)...].codeEnd(width: width) }
        if let close = ahead[i], close + width <= input.endIndex { return close }
        // A leading escaped backtick can split a backtick run so `i` is not a run start.
        if i > input.startIndex && input[i - 1] == ASCII.backtick {
            return input[(i + width)...].codeEnd(width: width)
        }
        return nil
    }

    func bracket(_ input: Bytes, after i: Int) -> Int? {
        guard indexed else { return input[i...].closingBracket() }
        if let close = brackets[i - 1], close < input.endIndex { return close }
        return nil
    }

    func bracketClose(atOpen open: Int) -> Int? {
        brackets[open]
    }
}
