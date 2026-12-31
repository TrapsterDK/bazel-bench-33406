# The final change must pass all tests. The version before the review must fail the two tests for it.
source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
D=$P/../bazel-review/source-dir-links
fix=${1:-fix}
for p in hardlink-sandbox "$fix" test; do git apply "$D/$p.patch" || exit 1; done
tests --test_output=all \
  //src/test/java/com/google/devtools/build/lib/sandbox:HardlinkSandboxedSpawnRunnerTest > out.log 2>&1
code=$?
cat out.log
grep -E '^(OK \(|Tests run:|[0-9]+\) )' out.log | sed "s/^/RESULT $fix: /"
echo "RESULT $fix: exit=$code"
if [ "$fix" = fix ]; then
  [ $code = 0 ] && grep -q '^OK (11 tests)' out.log
else
  [ $code = 3 ] && grep -qE '^[0-9]+\) sourceDirectory_withSymlinkToOutside' out.log &&
    grep -qE '^[0-9]+\) emptyTreeArtifact_' out.log
fi
code=$?
if [ $code = 0 ]; then echo "RESULT $fix: as expected"; else echo "RESULT $fix: NOT as expected"; fi
exit $code
