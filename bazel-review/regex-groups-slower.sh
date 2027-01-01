# CPU time of the change against the base for patterns that could get slower. No Bazel.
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

for side in base fix; do
  git checkout -q -- src
  [ "$side" = base ] || git apply "$P/regex-groups-fix.patch"
  sources=("$P/RegexBench.java")
  "$java/bin/javac" -proc:none -nowarn -d "$out/$side" -cp "$out/guava.jar" \
    "$lib/util/regex/RegexUtil.java" "$lib/util/StringEncoding.java" "$lib/unsafe/StringUnsafe.java" \
    "$lib/util/OS.java" "${sources[@]}"
done

lscpu | grep 'Model name'
echo "load $(cat /proc/loadavg)"
for round in $(seq 16); do
  for kind in 3 4 9 21; do
    [ $((round % 2)) = 0 ] && sides="base fix" || sides="fix base"
    for side in $sides; do
      echo "$side $("$java/bin/java" "${flags[@]}" -XX:+UseParallelGC -cp "$out/$side:$out/guava.jar" RegexBench "$kind")"
    done
  done
done | tee "$out/bench.txt"
python3 - "$out/bench.txt" <<'PY'
import collections, statistics, sys
runs = collections.defaultdict(lambda: collections.defaultdict(list))
for line in open(sys.argv[1]):
    side, kind, ns = line.split()
    runs[kind][side].append(float(ns))
assert len(runs) == 4
for kind, sides in runs.items():
    print("RESULT", kind, *(f"{side}={statistics.median(ns):.1f} ns ({min(ns):.1f}-{max(ns):.1f})" for side, ns in sorted(sides.items())))
PY
