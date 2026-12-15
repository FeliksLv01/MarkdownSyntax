# Compatibility tests

[Overview](../README.md) · [简体中文](README.zh-CN.md)

Run `bash Compatibility/run.sh` on macOS with Swift 6.2 or later, Git, tar and Python 3. The root Swift package builds independently of these tests.

`prepare.py` exports tagged 0.9.0 sources from swiftlang/swift-cmark and swiftlang/swift-markdown under the ignored `.build/compatibility` directory. It checks the pinned commit IDs. Set `SWIFT_CMARK_PATH` and `SWIFT_MARKDOWN_PATH` to use local repositories. By default it uses sibling repositories when available and clones missing ones. Changes to upstream working trees do not enter the test build.

## swift-cmark

The separate Probe executable parses input with MarkdownSyntax. Its HTML renderer implements the test suite's unsafe mode. Never use it to sanitize HTML. The round-trip check serializes the tree to Markdown, parses it again and normalizes HTML with the upstream helper.

| Suite | Direct | Round trip |
| --- | ---: | ---: |
| Spec | 670 | 670 |
| Regression | 26 | |
| Smart punctuation | 16 | |
| Extensions | 30 | 30 |
| Full info string | 4 | 4 |
| Table style attributes | 1 | 1 |

One extension case uses upstream's `<IGNORE>` marker. Both passes require successful processing there without comparing output. The 2,125 entity checks use the upstream character data, exceptions and substring comparison. See `.build/compatibility/failures.json` for comparison failures.

The 22 upstream pathological cases run in separate release processes under the upstream timeout. This suite opts into `.extendedNesting` and a 128 MiB stack (worker thread on macOS, process stack on Linux) for deep recursive trees. These measurements apply to that configuration. Regular comparison suites run on the default stack. Two additional partial-link regressions from api_test use 50,000 repetitions and a one-second timeout.

## CommonMark CJK-friendly Amendments

The [amendment project](https://github.com/tats-u/markdown-cjk-friendly/tree/d79439994e465ab32b8d476b02afd6f6501e4711/testcases) supplies shared inputs. The compatibility job fetches commit `d794399` into the build cache. Set `MARKDOWN_CJK_FRIENDLY_PATH` to a local Git repository containing that commit for offline use. The tests read committed data only and require no Node.js installation.

- With `.cjkFriendlyEmphasis` enabled, 123 paragraphs from six Markdown files must match the project's micromark HTML snapshots. They cover Han, kana, Hangul, symbols, supplementary characters, underscores and strikethrough.
- The 652 CommonMark examples and the complete non-CJK GFM document must produce identical HTML with the option off and on. These controls complement the swift-cmark checks above. Failure details are written to `.build/compatibility/failures.json`.

## swift-markdown

The integration package uses the original 300 XCTest cases. Its test-only manifest substitutes `Bridge.swift` for the CommonMark converter and a locked Swift counter for CAtomics. The bridge maps MarkdownSyntax nodes to upstream RawMarkup, projects source ranges and interprets table spans. The upstream Swift tree, walkers, formatters, editing, DocC and Doxygen implementations remain in use. Passing the suite measures this integration.

## Remaining differences

- **C ABI and internals.** No cmark symbols, mutable C nodes, allocators, parser callbacks, raw byte feed or malformed UTF-8 interface. Input is a Swift String.
- **Native parser coverage.** The C `api_test` executable is not run. Selected parser cases are ported to `Tests/MarkdownSyntaxTests/ConformanceTests.swift`. C source positions, table span variants and remaining renderer and parser option combinations do not have complete native coverage.
- **Swift API.** The public model does not implement upstream internal node APIs, range tracking, table spans, formatters, editing or DocC tooling. The adapter's range reconstruction is approximate.
- **Output.** No shipping HTML, XML, man, LaTeX, CommonMark or plaintext renderer. LaTeX math is represented as syntax nodes.
