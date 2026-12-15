"""Run the upstream pathological corpus in isolated five-second subprocesses."""
import subprocess, json, sys, time
from prepare import root, build
sys.path.insert(0,str(build/"swift-cmark-source/test"))
from pathological_tests import pathological, TIMEOUT

binary = root/"Compatibility/.build/release/Probe"
bad = []
command = [binary, "--stress"]
if sys.platform.startswith("linux"):
    # Use the process stack on Linux, where Foundation Thread differs from Darwin.
    import resource
    _, hard = resource.getrlimit(resource.RLIMIT_STACK)
    resource.setrlimit(resource.RLIMIT_STACK, (128 * 1024 * 1024, hard))
    command = [binary]
for name, (source, pattern) in pathological.items():
    data = json.dumps([dict(markdown=source,extensions=["table","autolink","extendedNesting"])]).encode()
    start = time.monotonic()
    try:
        output = subprocess.run(command,input=data,timeout=TIMEOUT,capture_output=True,check=True)
        result = json.loads(output.stdout)[0]
        status = "passed" if pattern.search(result) else "mismatch: "+repr(result[:80])
    except subprocess.TimeoutExpired:
        status = "timeout"
    except subprocess.CalledProcessError as exc:
        status = "error " + str(exc.returncode) + " " + exc.stderr.decode(errors="replace")[:600]
    print(name, status, round(time.monotonic()-start,2),flush=True)
    if status != "passed": bad.append(name)
print(len(pathological)-len(bad),"/",len(pathological))

# swift-cmark api_test/main.c also checks these at a larger size without extensions.
for prefix in ("[a](b", "[a](<b"):
    data = json.dumps([dict(markdown=prefix * 50000, extensions=[])]).encode()
    subprocess.run([binary], input=data, stdout=subprocess.DEVNULL, check=True, timeout=1)
    print("api_test partial link", prefix, "passed")
# Run local regressions in isolated Release processes on the default stack.
# Keep timing limits out of semantic assertions in the unit tests.
regressions = {
    "decreasing quote depth": "\n".join(">" * n + "a" for n in range(24, -1, -1)),
    "alternating quote markers": "> a\nb\n" * 20000,
    "alternating list indentation": "- a\n" + "  a\nb\n" * 20000,
    "lazy paragraphs in a quoted list": ">   - a\nlazy\n" + ">\n>     next\nlazy\n" * 10000,
    "indented lazy lines in a quoted list": "> - a" + "\n    lazy\n> ===" * 50000,
    "nested link labels": "[!x" * 4000 + "[a](u)" + "](u)" * 4000,
    "nested reference labels": "[a]: /url\n\n" + "[" * 20000 + "a" + "]" * 20000,
}
for name, source in regressions.items():
    data = json.dumps([dict(markdown=source, extensions=["table"])]).encode()
    subprocess.run([binary], input=data, stdout=subprocess.DEVNULL, check=True, timeout=1)
    print(name, "passed")
sys.exit(bool(bad))
