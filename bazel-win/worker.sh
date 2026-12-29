source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
target=//src/test/py/bazel:bazel_windows_symlinks_test
new=testInputOfEarlierRequestHeldOpenByAllIdleWorkers
git apply "$P/worker.patch" || exit 1
timed with-all-unit //src/test/java/com/google/devtools/build/lib/worker:WorkerTests
timed with-all $target
for i in 1 2 3; do
  timed "with-new-$i" $target --test_filter=$new
done
git apply -R "$P/worker-main.patch" || exit 1
git diff --stat | tail -1
for i in 1 2 3; do
  timed "without-new-$i" $target --test_filter=$new
done
