# The shell tests of sandboxed workers, before and after the change. The sandbox flags are those of ci-macos in Bazel's .bazelrc.
source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
D=$P/../bazel-review
mkdir -p "$shared"
run() {
  tests --cache_test_results=no --sandbox_writable_path="$shared" --sandbox_default_allow_network=true \
    //src/test/shell/integration:bazel_sandboxed_worker_test
}
git apply "$D/worker-tracking-base.patch" || exit 1
run
echo "RESULT shell test before the change exit=$?"
git apply "$D/worker-tracking.patch" || exit 1
run
code=$?
echo "RESULT shell test with the change exit=$code"
exit $code
