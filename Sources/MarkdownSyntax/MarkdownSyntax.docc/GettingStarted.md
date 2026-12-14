# Parse your first document

Install MarkdownSyntax with Swift Package Manager and inspect a heading and a formula.

## Add the package

Use a Swift 6.0 or newer toolchain (zero external or framework dependencies). In Xcode, add the [GitHub repository](https://github.com/FeliksLv01/MarkdownSyntax) as a package dependency, select version 0.2.0 or later in the 0.2 series and add the MarkdownSyntax product to your target.

For a Swift package, add this dependency to the package manifest.

```swift
.package(url: "https://github.com/FeliksLv01/MarkdownSyntax.git", .upToNextMinor(from: "0.2.0"))
```

Add the library product to the target that will import it.

```swift
.product(name: "MarkdownSyntax", package: "MarkdownSyntax")
```

## Inspect the result

Pass Markdown to ``MarkdownDocument/init(parsing:options:)``. The first block below is a heading. The second stores the formula body without the double dollar signs.

```swift
import MarkdownSyntax

let document = MarkdownDocument(parsing: #"""
# Physics

$$
F = ma
$$
"""#)

for block in document.blocks {
    switch block {
    case .heading(let level, _): print("H\(level)")
    case .math(let formula): print(formula)
    default: break
    }
}
```

This prints `H1` and `F = ma`. Inline formulas instead appear inside paragraph, heading or table content. Continue with <doc:Parsing> to select extensions or <doc:Walking> to find nested content.

## Run a complete example

From the repository root, run the [Inspect example](https://github.com/FeliksLv01/MarkdownSyntax/tree/main/Examples). Without arguments it compares a stream of five chunks with a full parse. Pass a file path to inspect your own UTF-8 document.

```sh
swift run --package-path Examples Inspect
swift run --package-path Examples Inspect README.md
```
