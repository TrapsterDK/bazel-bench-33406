source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
D=$P/../bazel-review
pkg=//src/test/java/com/google/devtools/build/lib
git apply "$D/worker-windows.patch" || exit 1
tests $pkg/worker:WorkerTests $pkg/actions:ActionsTests
code=$?
echo "RESULT with exit=$code"
exit $code
