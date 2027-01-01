# CPU time of the change without a limit on the number of literals, against the base. No Bazel.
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

for side in base unlimited; do
  git checkout -q -- src
  [ "$side" = base ] || { git apply "$P/regex-groups-fix.patch"; sed -i "s/MAX_REQUIRED_LITERALS = 32;/MAX_REQUIRED_LITERALS = 100000;/" "$lib/util/regex/RegexUtil.java"; grep -q "= 100000;" "$lib/util/regex/RegexUtil.java"; }
  sources=("$P/RegexBench.java")
  "$java/bin/javac" -proc:none -nowarn -d "$out/$side" -cp "$out/guava.jar" \
    "$lib/util/regex/RegexUtil.java" "$lib/util/StringEncoding.java" "$lib/unsafe/StringUnsafe.java" \
    "$lib/util/OS.java" "${sources[@]}"
done

lscpu | grep 'Model name'
echo "load $(cat /proc/loadavg)"
for round in 1 2 3; do
  for kind in mixed bin-dirs extensions; do
    for count in 8 16 24 32 48 64 128; do
      [ $((round % 2)) = 0 ] && sides="base unlimited" || sides="unlimited base"
      for side in $sides; do
        echo "$side $("$java/bin/java" "${flags[@]}" -XX:+UseParallelGC -cp "$out/$side:$out/guava.jar" RegexBench "$kind" "$count")"
      done
    done
  done
done | tee "$out/bench.txt"
python3 - "$out/bench.txt" <<'PY'
import collections, statistics, sys
runs = collections.defaultdict(lambda: collections.defaultdict(list))
for line in open(sys.argv[1]):
    side, kind, ns = line.split()
    runs[kind][side].append(float(ns))
assert len(runs) == 21
for kind, sides in runs.items():
    print("RESULT", kind, *(f"{side}={statistics.median(ns):.1f} ns ({min(ns):.1f}-{max(ns):.1f})" for side, ns in sorted(sides.items())))
PY
