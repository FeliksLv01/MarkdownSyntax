import Foundation
import MarkdownSyntax

// Run each workload in its own process to measure peak resident memory separately.
let cases: [String: () -> String] = [
    "plain": { String(repeating: "中文 text 123. ", count: 16_384) },
    "paragraphs": { String(repeating: "A paragraph with **bold** and `code`.\n\n", count: 4096) },
    "forward": {
        String(repeating: "A stable paragraph.\n\n", count: 2048)
            + "[see][ref]\n\n[ref]: https://example.org\n\n"
            + String(repeating: "A later paragraph with [ref].\n\n", count: 512)
    },
    "defined": { "[ref]: /target\n\n" + String(repeating: "A paragraph with [ref].\n\n", count: 1024) },
    "mixed": { String(repeating: "# Title\n\n- [x] done\n- task\n\nText with *emphasis* and \\(x\\).\n\n", count: 1024) }
]
guard CommandLine.arguments.count > 1, let source = cases[CommandLine.arguments[1]]?() else {
    fatalError("Choose a workload from \(cases.keys.sorted())")
}
let width = Int(CommandLine.arguments.dropFirst(2).first ?? "64")!
precondition(width > 0)
var chunks = [String]()
var rest = source[...]
while !rest.isEmpty {
    let chunk = rest.prefix(width)
    chunks.append(String(chunk))
    rest = rest[chunk.endIndex...]
}

@inline(never)
func replay(_ chunks: [String]) -> (MarkdownDocument, Int) {
    var stream = MarkdownStream()
    var snapshot = MarkdownDocument()
    var replacements = 0
    for chunk in chunks {
        let change = stream.append(chunk)
        replacements += change.blocks.count
        change.apply(to: &snapshot)
    }
    return (snapshot, replacements)
}

let expected = MarkdownDocument(parsing: source)
let replacements: Int = {
    let (doc, count) = replay(chunks)
    precondition(doc == expected)
    return count
}()
var samples = [Double]()
for _ in 0 ..< 5 {
    let start = DispatchTime.now().uptimeNanoseconds
    let (doc, count) = replay(chunks)
    let elapsed = DispatchTime.now().uptimeNanoseconds - start
    precondition(doc == expected && count == replacements)
    samples.append(Double(elapsed) / 1e6)
}
print("\(CommandLine.arguments[1]),\(source.utf8.count),\(width),\(chunks.count),\(replacements),\(samples.sorted()[2])")
