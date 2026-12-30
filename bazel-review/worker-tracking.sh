# The sandbox tracking of workers on the real file system of the runner, before and after the fixes.
source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
D=$P/../bazel-review
pkg=//src/test/java/com/google/devtools/build/lib
native=$pkg/worker:WorkerExecRootNativeFileSystemTest
git apply "$D/worker-tracking-base.patch" || exit 1
tests --test_output=all $native
echo "RESULT before the fixes exit=$?"
git apply "$D/worker-tracking.patch" || exit 1
tests --test_output=all --cache_test_results=no $native
native_code=$?
echo "RESULT native file system exit=$native_code"
targets=($pkg/worker:WorkerTests $pkg/sandbox:SmallTests)
if [ "$RUNNER_OS" != Windows ]; then
  targets+=(//src/test/shell/integration:bazel_sandboxed_worker_test)
  mkdir -p "$shared"
  targets+=(--sandbox_writable_path="$shared")
fi
tests "${targets[@]}"
code=$?
echo "RESULT with the fixes exit=$code"
exit $((native_code + code))
