#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 -B Compatibility/prepare.py
python3 -B -m doctest .build/compatibility/swift-cmark-source/test/normalize.py
swift build --package-path Compatibility
python3 -B Compatibility/check.py
swift build --package-path Compatibility -c release
python3 -Bu Compatibility/stress.py
swift test --package-path .build/compatibility/swift-markdown-source
