"""Compare CJK-friendly fixtures against upstream HTML and non-CJK inputs against our baseline."""
import json
import re
import subprocess

from prepare import cjk_repo, cjk_revision


def read(path):
    return subprocess.check_output(
        ["git", "-C", cjk_repo, "show", f"{cjk_revision}:{path}"], encoding="utf-8"
    )


def snapshots():
    # Read the pinned Vitest string snapshots as data, without executing JavaScript.
    files = {
        "micromark-extension-cjk-friendly": "micromark",
        "micromark-extension-cjk-friendly-gfm-strikethrough": "micromarkStrikethrough",
    }
    outputs = {}
    for package, name in files.items():
        text = read(f"packages/{package}/test/__snapshots__/{name}.spec.ts.snap")
        for title, html in re.findall(r'exports\[`[^\n]+? > ([^\n]+?) 1`\] = `\n"(.*?)"\n`;', text, re.S):
            outputs[title] = html.replace(r"\`", "`")
    return outputs


def snapshot_tests():
    titles = {
        "strong": "** around Kana/Han is converted to <strong>",
        "korean": "** around Korean is converted to <strong>",
        "pseudo-emoji": "** around pseudo-emoji (CJK symbols that are also unqualified-emoji) is converted to <strong>",
        "non-bmp": "recognizes non-BMP punctuation and symbols",
        "underscore-cjk-punct": "process underscores around CJK punctuation",
        "gfm-strikethrough": "Compatible with CJK",
    }
    expected = snapshots()
    for name, title in titles.items():
        inputs = read(f"testcases/{name}.md").strip().split("\n\n")
        paragraphs = expected[title].splitlines(keepends=True)
        if len(inputs) != len(paragraphs):
            raise ValueError(f"Unexpected paragraph count in {name}")
        flags = ["cjkFriendlyEmphasis"]
        if name == "gfm-strikethrough":
            flags.append("strikethrough")
        for i, (markdown, html) in enumerate(zip(inputs, paragraphs), 1):
            yield dict(section=name, example=i, markdown=markdown, extensions=flags, html=html)


def check(render):
    tests = list(snapshot_tests())
    if len(tests) != 123:
        raise ValueError("Expected 123 CJK snapshot paragraphs")
    bad = [dict(suite="cjk", actual=a, **t) for t, a in zip(tests, render(tests)) if a != t["html"]]
    print("cjk snapshots", len(tests) - len(bad), "/", len(tests))

    # Upstream checks for unchanged behavior, including the complete GFM table and multi-line cases.
    controls = [dict(example=t["example"], markdown=t["markdown"], extensions=[])
                for t in json.loads(read("testcases/commonmark.json"))]
    if len(controls) != 652:
        raise ValueError("Expected 652 CommonMark controls")
    controls.append(dict(example="gfm-non-cjk", markdown=read("testcases/gfm-non-cjk.md"),
                         extensions=["table", "strikethrough", "autolink"]))
    baseline = render(controls)
    if "<table" not in baseline[-1] or "<del>" not in baseline[-1]:
        raise ValueError("GFM extensions missing from the non-CJK control")
    for t in controls:
        t["extensions"].append("cjkFriendlyEmphasis")
    changed = [dict(suite="cjk-control", actual=a, html=b, **t)
               for t, a, b in zip(controls, render(controls), baseline) if a != b]
    print("cjk controls", len(controls) - len(changed), "/", len(controls))
    return bad + changed
