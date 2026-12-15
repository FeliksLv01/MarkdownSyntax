import json, subprocess, sys, re
import cjk
from prepare import root, build
from collections import Counter

cmark = build / "swift-cmark-source"
sys.path.insert(0,str(cmark/'test'))
from spec_tests import get_tests
from normalize import normalize_html
binary = root / "Compatibility/.build/debug/Probe"
exts = "table strikethrough autolink tagfilter footnotes tasklist".split()

def render(items):
    data = json.dumps([dict(markdown=t['markdown'],extensions=t['extensions']) for t in items]).encode()
    actual = json.loads(subprocess.check_output([binary],input=data))
    assert len(actual) == len(items)
    return actual

def main():
    failures = cjk.check(render)
    for name,flags in [('spec',[]),('regression',[]),('smart_punct',['smart']),('extensions',exts),
                       ('extensions-full-info-string',['full']),('extensions-table-prefer-style-attributes',exts+['style'])]:
        tests = get_tests(cmark/'test'/(name+'.txt'))
        for test in tests: test["extensions"] = test["extensions"] + flags
        bad = [dict(suite=name,actual=a,**t) for t,a in zip(tests,render(tests)) if a != t['html'] and t['html'].strip() != '<IGNORE>']
        failures += bad
        print(name,len(tests)-len(bad),'/',len(tests),Counter(t['section'] for t in bad),flush=True)
        if name == "spec" or name.startswith("extensions"):
            for test in tests: test["extensions"] = test["extensions"] + ["roundtrip"]
            bad = [dict(suite=name+"-roundtrip",actual=a,**t) for t,a in zip(tests,render(tests))
                   if t["html"].strip() != "<IGNORE>" and normalize_html(a.replace("<!-- end list -->\n","")) != normalize_html(t["html"])]
            print("roundtrip",name,len(tests)-len(bad),"/",len(tests),flush=True)
            failures += bad
    entries = re.findall(r'^\{\(unsigned char\*\)"([^"]+)", \{([^}]+)\}',(cmark/"src/entities.inc").read_text(),re.M)
    expected = {key:bytes(map(int,values.split(", ")[:-1])).decode() for key,values in entries}
    assert len(expected) == 2125
    expected.update(quot="&quot;",QUOT="&quot;",nvlt="&lt;⃒",nvgt="&gt;⃒")
    items = [dict(markdown="&"+key+";",extensions=[]) for key in expected]
    bad = [dict(suite="entities",actual=a,html=e,**t) for t,a,e in zip(items,render(items),expected.values()) if e not in a]
    failures += bad
    print("entities",len(items)-len(bad),"/",len(items))
    (build/'failures.json').write_text(json.dumps(failures,ensure_ascii=False,indent=2))
    return bool(failures)
if __name__ == '__main__': sys.exit(main())
