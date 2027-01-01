# RemoteTests in shards, with the slowest tests and, after a timeout, the threads that are not daemons.
set -uo pipefail
P=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
. "$P/prefetch-cpu-common.sh"
[ "$side" = base ] || git apply "$P/prefetch-cpu.patch" || exit 1
target=//src/test/java/com/google/devtools/build/lib/remote:RemoteTests
bz test --test_output=errors --cache_test_results=no --test_timeout=1500 --test_sharding_strategy=forced=6 --local_test_jobs=3 --test_summary=detailed "$target" > test.log 2>&1
code=$?
logs=$(bz info bazel-testlogs 2>/dev/null)/src/test/java/com/google/devtools/build/lib/remote/RemoteTests
python3 - "$logs" "$side" <<'PY'
import glob, re, sys, xml.etree.ElementTree as E
cases = []
for f in sorted(glob.glob(sys.argv[1] + "/**/test.xml", recursive=True)):
    shard = f.split("/")[-2]
    try:
        got = [(float(c.get("time") or 0), shard, c.get("classname") + "." + c.get("name"), [k.tag for k in c]) for c in E.parse(f).iter("testcase")]
    except E.ParseError as e:
        print("RESULT", sys.argv[2], shard, "unreadable test.xml:", e)
        continue
    print("RESULT", sys.argv[2], shard, "tests", len(got), "seconds", round(sum(c[0] for c in got), 1))
    cases += got
print("RESULT", sys.argv[2], "tests", len(cases), "not passed", [c for c in cases if c[3]][:20])
for c in sorted(cases, reverse=True)[:12]:
    print("SLOW", *c)
PY
grep -E '^(//|  *Shard|  *\S+Tests)|TIMEOUT|FAILED|^[0-9]+\) ' test.log | sort | uniq -c | head -40
awk '/^"/ {p = !/\(daemon\)/} p' test.log | head -200
echo "RESULT done $side exit=$code after ${SECONDS}s"
exit $code
