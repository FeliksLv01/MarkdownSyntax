import MarkdownSyntax
import XCTest

final class WalkerTests: XCTestCase {
    func testSourceOrderAndPruning() {
        struct Collector: MarkdownWalker {
            var values = [String]()

            mutating func visit(_ inline: MarkdownInline) {
                switch inline {
                case .text(let value): values.append(value)
                case .image: break
                default: descend(into: inline)
                }
            }
        }

        let document = MarkdownDocument(
            parsing: """
                # **Title**

                > - [link](example)

                | h |
                | - |
                | *cell* |

                ![hidden](image.png)
                """)
        var walker = Collector()
        walker.walk(document)
        XCTAssertEqual(walker.values, ["Title", "link", "h", "cell"])
    }
}
