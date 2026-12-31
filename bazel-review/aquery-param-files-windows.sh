source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
tests //src/test/java/com/google/devtools/build/lib/buildtool:AqueryBuildToolTest
code=$?
echo "RESULT with exit=$code"
exit $code
