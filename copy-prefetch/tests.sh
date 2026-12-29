source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
D=$P/../copy-prefetch
git apply "$D/lock.patch" && git apply "$D/fix.patch" || exit 1
target=//src/test/java/com/google/devtools/build/lib/remote:RemoteTests
tests "$target"
code=$?
xml=$(bz info bazel-testlogs 2>/dev/null | tr -d '\r')/src/test/java/com/google/devtools/build/lib/remote/RemoteTests/test.xml
for test in createSymbolicLink_whileTargetIsMovedIntoPlace_waitsForMove \
  createSymbolicLink_targetBelowSymlinkToDirectory_waitsForMove \
  createSymbolicLink_whileTargetIsReplacedByCopy_waitsForCopy \
  prefetchFiles_whileSymlinkInChainIsReplacedByCopy_waitsForCopy \
  downloadOutputs_outputSymlinkToFileBeingPrefetched_waitsForMove; do
  echo "TEST $(grep -A1 -oE "<testcase name=[\"']$test[\"'].*" "$xml" | cut -c1-300 | tr '\n' ' ')"
done
echo "RESULT tests exit=$code, expected 0"
exit $code
