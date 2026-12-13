#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=.build/documentation
mkdir -p "$out"
swift package dump-symbol-graph --skip-synthesized-members
# SwiftPM uses different graph directories depending on the build system.
bin=$(swift build --show-bin-path)
graphs="$(dirname "$bin")/symbolgraph"
for path in "$graphs" .build/out/symbolgraph .build/*/symbolgraph; do
    if [[ -f "$path/MarkdownSyntax.symbols.json" ]]; then
        graphs="$path"
        break
    fi
done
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
