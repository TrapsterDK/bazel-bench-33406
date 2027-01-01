# Compares RegexUtil of the checked out commit (base), with an earlier version of the change (earlier)
# and with the change (fix), and the change with java.util.regex on generated patterns. No Bazel.
set -euo pipefail
P=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
lib=src/main/java/com/google/devtools/build/lib
out=$RUNNER_TEMP/micro
mkdir -p "$out"
java=${JAVA_HOME_25_X64:-}
if [ -z "$java" ]; then
  mkdir "$out/jdk"
  curl -fsSL "https://api.adoptium.net/v3/binary/latest/25/ga/linux/x64/jdk/hotspot/normal/eclipse" |
    tar xz -C "$out/jdk" --strip-components=1
  java=$out/jdk
fi
"$java/bin/java" -version
curl -fsSL -o "$out/guava.jar" \
  https://repo1.maven.org/maven2/com/google/guava/guava/33.5.0-jre/guava-33.5.0-jre.jar
flags=(--add-opens=java.base/java.lang=ALL-UNNAMED --sun-misc-unsafe-memory-access=allow -Xmx2g)

for side in base earlier fix; do
  git checkout -q -- src
  [ "$side" = base ] || git apply "$P/regex-groups-$side.patch"
  sources=("$P/RegexBench.java")
  [ "$side" = base ] || sources+=("$P/RegexGen.java")
  "$java/bin/javac" -proc:none -nowarn -d "$out/$side" -cp "$out/guava.jar" \
    "$lib/util/regex/RegexUtil.java" "$lib/util/StringEncoding.java" "$lib/unsafe/StringUnsafe.java" \
    "$lib/util/OS.java" "${sources[@]}"
done

lscpu | grep 'Model name'
echo "load $(cat /proc/loadavg)"
for round in 1 2 3 4 5; do
  for kind in 0 1 2 3 4 5 6 7 8 9 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25; do
    case $((round % 3)) in
      0) sides="base earlier fix" ;;
      1) sides="earlier fix base" ;;
      2) sides="fix base earlier" ;;
    esac
    for side in $sides; do
      echo "$side $("$java/bin/java" "${flags[@]}" -XX:+UseParallelGC -cp "$out/$side:$out/guava.jar" RegexBench "$kind")"
    done
  done
done | tee "$out/bench.txt"
echo "load $(cat /proc/loadavg)"

failed=0
python3 - "$out/bench.txt" <<'PY' || failed=1
import collections, statistics, sys
runs = collections.defaultdict(lambda: collections.defaultdict(list))
for line in open(sys.argv[1]):
    side, kind, ns = line.split()
    runs[kind][side].append(float(ns))
bad = False
for kind, sides in runs.items():
    median = {side: statistics.median(ns) for side, ns in sides.items()}
    limit = 0.8 if kind in ("issue-32287", "issue-32287-test-outputs", "testlogs", "suffixes", "wildcard-in-group", "file-names-x3", "extensions-x4", "bin-dirs-x10", "names-x26") else 1.15
    if kind == "names-x26-all-match":  # each string contains a literal, so the search is an extra cost
        limit = float("inf")
    ok = len(sides) == 3 and median["fix"] <= limit * median["base"]
    bad |= not ok
    print("RESULT", "ok" if ok else "BAD", kind, *(
        f"{side}={median[side]:.1f} ns ({min(ns):.1f}-{max(ns):.1f}, n={len(ns)})" for side, ns in sorted(sides.items())))
slow = {kind: statistics.median(s["earlier"]) / statistics.median(s["base"]) for kind, s in runs.items()}
print("RESULT slower in the earlier version:", *(f"{k} x{v:.2f}" for k, v in slow.items() if v > 1.15))
sys.exit(bad)
PY
for seed in 41 42 43 44; do
  "$java/bin/java" "${flags[@]}" -cp "$out/fix:$out/guava.jar" RegexGen "$seed" 60 > "$out/gen-$seed.txt" 2>&1 &
  pids[seed]=$!
done
for seed in 41 42 43 44; do
  if wait "${pids[seed]}" && grep -q ' bad 0$' "$out/gen-$seed.txt"; then echo "RESULT ok $(cat "$out/gen-$seed.txt")"
  else echo "RESULT BAD seed $seed"; tail -20 "$out/gen-$seed.txt"; failed=1; fi
done
echo "RESULT failed=$failed"
exit "$failed"
