"""Materialize pinned test sources without linking a second Markdown parser."""
import os
import subprocess
from pathlib import Path

root = Path(__file__).resolve().parents[1]
build = root / ".build" / "compatibility"

cjk_revision = "d79439994e465ab32b8d476b02afd6f6501e4711"
cjk_repo = Path(os.environ.get("MARKDOWN_CJK_FRIENDLY_PATH", build / "markdown-cjk-friendly"))

def upstream(name, revision):
    path = Path(os.getenv(name.upper().replace("-", "_") + "_PATH", root.parent / name))
    if not path.is_dir():
        path = build / name
        if not path.exists():
            subprocess.run(["git","clone","--depth","1","--branch","0.9.0",
                            f"https://github.com/swiftlang/{name}.git", path],check=True)
    resolved = subprocess.check_output(["git","-C",path,"rev-parse","0.9.0^{commit}"],text=True).strip()
    if resolved != revision:
        raise ValueError(f"Unexpected {name} tag {resolved}")
    dest = build / (name + "-source")
    dest.mkdir(exist_ok=True,parents=True)
    with subprocess.Popen(["git","-C",path,"archive",revision],stdout=subprocess.PIPE) as p:
        subprocess.run(["tar","-xf","-","-C",dest],stdin=p.stdout,check=True)
        if p.wait(): raise RuntimeError("git archive failed")
    return dest

def prepare_cjk():
    if "MARKDOWN_CJK_FRIENDLY_PATH" not in os.environ:
        if not (cjk_repo / "HEAD").exists():
            subprocess.run(["git", "init", "--bare", "-q", cjk_repo], check=True)
        git = ["git", "--git-dir", cjk_repo]
        if subprocess.run(git + ["cat-file", "-e", cjk_revision]).returncode:
            subprocess.run(git + ["fetch", "--depth=1", "https://github.com/tats-u/markdown-cjk-friendly.git",
                                  cjk_revision], check=True)
    subprocess.run(["git", "-C", cjk_repo, "cat-file", "-e", cjk_revision + "^{commit}"], check=True)

def prepare():
    build.mkdir(exist_ok=True,parents=True)
    prepare_cjk()
    upstream("swift-cmark","08ddb528923cc1a6527e02b7a1aee9e516ca749a")
    dest = upstream("swift-markdown","25cb61d3482054b09ae76ca4f281b1bfe7fe5a43")
    for manifest in dest.glob('Package@swift-*.swift'):
        manifest.unlink()
    (dest / "Package.swift").write_text('''// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "Integration", platforms: [.macOS(.v10_15)],
  products: [.library(name:"Markdown",targets:["Markdown"])], dependencies: [.package(name:"MarkdownSyntax",path:"../../..")],
  targets: [
    .target(name:"Markdown", dependencies:[.product(name:"MarkdownSyntax",package:"MarkdownSyntax")],
            exclude:["CMakeLists.txt"]),
    .testTarget(name:"MarkdownTests",dependencies:["Markdown"],resources:[.process("Visitors/Everything.md")])
  ], swiftLanguageModes: [.v5])
''')
    (dest/'Sources/Markdown/Parser/CommonMarkConverter.swift').write_text((root/'Compatibility/Bridge.swift').read_text())
    (dest/'Sources/Markdown/Utility/AtomicCounter.swift').write_text('''import Foundation
struct AtomicCounter {
    private static let lock = NSLock()
    private static var value: UInt64 = 0
    static var current: UInt64 { lock.lock(); defer { lock.unlock() }; return value }
    static func next() -> UInt64 { lock.lock(); defer { lock.unlock() }; value += 1; return value }
}
''')

if __name__ == "__main__":
    prepare()
