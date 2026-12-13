#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=.build/documentation
# Restrict symbol extraction to the public library. Some SwiftPM versions
# also try to export the generated package test runner.
graphs=$(mktemp -d)
trap 'rm -rf "$graphs"' EXIT
mkdir -p "$out"
xcrun swiftc -swift-version 6 -parse-as-library -module-name MarkdownSyntax \
    -emit-module -emit-module-path "$graphs/MarkdownSyntax.swiftmodule" \
    -emit-symbol-graph -emit-symbol-graph-dir "$graphs" \
    -symbol-graph-minimum-access-level public -symbol-graph-skip-synthesized-members \
    Sources/MarkdownSyntax/*.swift
test -f "$graphs/MarkdownSyntax.symbols.json"
xcrun docc convert Sources/MarkdownSyntax/MarkdownSyntax.docc \
    --additional-symbol-graph-dir "$graphs" \
    --fallback-display-name MarkdownSyntax \
    --fallback-bundle-identifier org.felikslv.MarkdownSyntax \
    --hosting-base-path MarkdownSyntax --transform-for-static-hosting \
    --warnings-as-errors --output-dir "$out/MarkdownSyntax"
site="$out/MarkdownSyntax"
test -s "$site/documentation/markdownsyntax/index.html"
cat > "$site/index.html" <<'HTML'
<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>MarkdownSyntax Documentation</title>
<meta http-equiv="refresh" content="0;url=./documentation/markdownsyntax/"></head>
<body><a href="./documentation/markdownsyntax/">MarkdownSyntax Documentation</a></body></html>
HTML
