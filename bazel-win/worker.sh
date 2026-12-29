source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
target=//src/test/py/bazel:bazel_windows_symlinks_test
new=testInputOfEarlierRequestHeldOpenByAllIdleWorkers
base=$(git rev-parse HEAD)
git apply "$P/worker.patch" || exit 1
timed with-all-unit //src/test/java/com/google/devtools/build/lib/worker:WorkerTests
timed with-all $target
for i in 1 2 3; do
  timed "with-new-$i" $target --test_filter=$new
done
git checkout -q "$base" -- src/main
git status --short
for i in 1 2 3; do
  timed "without-new-$i" $target --test_filter=$new
done
