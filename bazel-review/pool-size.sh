source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
set -euo pipefail
D=$P/../bazel-review/pool-size
out=$PWD/../pool-size-out
mkdir -p "$out"
build() {
  bz build -c opt //src:bazel > "$out/build-$1.log" 2>&1 || { tail -100 "$out/build-$1.log"; exit 1; }
  cp bazel-bin/src/bazel "$out/bazel-$1"
  chmod u+w "$out/bazel-$1"
  sha256sum "$out/bazel-$1"
}
git rev-parse HEAD
git apply --index "$D/prerequisite.patch"
echo "old tree $(git write-tree)"
build old
git apply --index "$D/change.patch"
echo "new tree $(git write-tree)"
build new
bazel shutdown
python3 "$D/run.py" "$out/bazel-old" "$out/bazel-new" "$D/project" "$out/measure" --runs="${RUNS:-6}"
echo "==== raw results"
cat "$out/measure/results.jsonl"
