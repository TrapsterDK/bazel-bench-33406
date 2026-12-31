source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
git apply "$P/../bazel-review/staging-tests.patch" || exit 1
tests //src/test/java/com/google/devtools/build/lib/worker:WorkerTests //src/test/java/com/google/devtools/build/lib/sandbox:SmallTests //src/test/java/com/google/devtools/build/lib/sandbox:SpawnRunnerTests
