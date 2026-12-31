source "$(dirname "${BASH_SOURCE[0]}")/pairs.sh"
fix=db2427c06f8a4cd4be1d3c58315caed2531f3101
base=$(git rev-parse HEAD)
fetch_fix "$fix"
git diff --stat "$base" "$fix"
build base
git checkout -q "$fix"
build fix
tests -c opt //src/test/java/com/google/devtools/build/lib/worker:WorkerTests
bazel shutdown
python3 "$P/../bazel-review/worker-staging-bench.py" "$out/bazel-base" "$out/bazel-fix" "$out/measure"
