#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Keep the unmodified baseline separate from the compatibility adapter.
python3 -B - <<'PY'
from Compatibility import prepare
prepare.build = prepare.root / "Benchmarks/.build/upstream"
prepare.build.mkdir(parents=True, exist_ok=True)
cmark = prepare.upstream("swift-cmark", "08ddb528923cc1a6527e02b7a1aee9e516ca749a")
link = prepare.build / "cmark"
if not link.exists():
    link.symlink_to(cmark.name, target_is_directory=True)
prepare.upstream("swift-markdown", "25cb61d3482054b09ae76ca4f281b1bfe7fe5a43")
PY
export SWIFTCI_USE_LOCAL_DEPS=1
swift build --package-path Benchmarks -c release >&2
Benchmarks/.build/release/Benchmark Benchmarks/.build/upstream/cmark/test/spec.txt "$@"
