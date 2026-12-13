#!/usr/bin/env bash
# Export a source-only Swift package for offline use. No UI or binary artifacts.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
stage=$(mktemp -d "$PWD/.build/package.XXXXXX")
trap 'rm -rf "$stage"' EXIT
root="$stage/MarkdownSyntax"
mkdir -p "$root/Sources/MarkdownSyntax"
cp Sources/MarkdownSyntax/*.swift "$root/Sources/MarkdownSyntax/"
# The standalone archive has no test sources. Keep the library product unchanged.
sed '/^[[:space:]]*\.testTarget(/d' Package.swift > "$root/Package.swift"
swift build --package-path "$root" --scratch-path "$stage/build" -c release
(cd "$stage" && zip -q -r MarkdownSyntax.zip MarkdownSyntax)
mv "$stage/MarkdownSyntax.zip" .build/MarkdownSyntax.zip
echo "$PWD/.build/MarkdownSyntax.zip"
