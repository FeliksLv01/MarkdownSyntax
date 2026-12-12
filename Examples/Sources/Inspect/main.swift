import Foundation
import MarkdownSyntax

struct Inspector: MarkdownWalker {
    mutating func visit(_ block: MarkdownBlock) {
        switch block {
        case .heading(let level, _): print("Heading H\(level)")
        case .math(let formula): print("Display math  \(formula)")
        case .table(let table): print("Table  \(table.rows.count) rows, \(table.header.count) columns")
        default: break
        }
        descend(into: block)
    }

    mutating func visit(_ inline: MarkdownInline) {
        switch inline {
        case .link(let target, _): print("Link  \(target.url)")
        case .math(let formula): print("Inline math  \(formula)")
        default: break
        }
        descend(into: inline)
    }
}

func inspect(_ document: MarkdownDocument) {
    print("\(document.blocks.count) top-level blocks")
    var inspector = Inspector()
    inspector.walk(document)
}

if let path = CommandLine.arguments.dropFirst().first {
    let source = try String(contentsOfFile: path, encoding: .utf8)
    inspect(MarkdownDocument(parsing: source))
} else {
    // The last chunk resolves a link in an earlier paragraph.
    let chunks = [
        "# Physics\n\n",
        "See [notes][ref] for \\(E = mc^2\\).\n\n",
        "$$\nF = ma\n",
        "$$\n\n",
        "[ref]: https://example.org/notes\n",
    ]
    var stream = MarkdownStream()
    var snapshot = MarkdownDocument()
    for (index, chunk) in chunks.enumerated() {
        let update = stream.append(chunk)
        update.apply(to: &snapshot)
        print("Chunk \(index + 1)  replace from block \(update.replaceFrom), insert \(update.blocks.count)")
    }

    let full = MarkdownDocument(parsing: chunks.joined())
    precondition(snapshot == full, "The sample must match a full parse")
    inspect(snapshot)
}
