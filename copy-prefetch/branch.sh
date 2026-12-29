source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
tests //src/test/java/com/google/devtools/build/lib/remote:RemoteTests
code=$?
echo "RESULT branch exit=$code, expected 0"
exit $code
