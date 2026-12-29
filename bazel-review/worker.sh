source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
D=$P/../bazel-review
pkg=//src/test/java/com/google/devtools/build/lib
git apply "$D/worker.patch" || exit 1
tests $pkg/worker:WorkerTests $pkg/actions:ActionsTests
code=$?
echo "RESULT with exit=$code"
if [ "$RUNNER_OS" = Linux ]; then
  git apply -R "$D/worker-mark.patch" || exit 1
  tests $pkg/worker:WorkerTests
  echo "RESULT without the mark exit=$?, expected 3"
fi
exit $code
