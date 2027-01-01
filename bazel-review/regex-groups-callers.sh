# RegexUtilTest has to fail with only the tests of the change. With the whole change, it and the
# unit tests of the code that uses RegexUtil have to pass. A failing one also runs without it.
set -uo pipefail
P=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
patches=(regex-groups-test regex-groups-fix)
if [ "$RUNNER_OS" = Windows ]; then
  P=$(cygpath -m "$P")
  # The base of this row lacks the commit that the change builds on, so these have both.
  patches=(regex-groups-win-test regex-groups-win-main)
fi
. "$P/prefetch-cpu-common.sh"
T=src/test/java/com/google/devtools
code=0
git apply "$P/${patches[0]}.patch" || exit 1
check "red RegexUtilTest" 1 "//$T/build/lib/util/regex:RegexUtilTest" "" || code=1
git apply "$P/${patches[1]}.patch" || exit 1
failures=()
while read -r target filter; do
  # The base of the Windows row doesn't have this test yet.
  [ "$RUNNER_OS $filter" != "Windows CanonicalizeCommandTest" ] || continue
  check "fix $filter" 0 "//$T/$target" "$filter" < /dev/null || { code=1; failures+=("$target $filter"); }
done <<END
build/lib/util/regex:RegexUtilTest RegexUtilTest
build/lib/remote:RemoteTests RemoteOutputCheckerTest
common/options:AllTests RegexPatternConverterTest
build/lib/exec/local:AllowedLocalActionsTest AllowedLocalActionsTest
build/lib/exec/local:LocalSpawnRunnerTest LocalSpawnRunnerTest
build/lib/worker:WorkerTests WorkerSpawnRunnerTest
build/lib/dynamic:DynamicExecutionModuleTest DynamicExecutionModuleTest
build/lib/runtime:RuntimeTests CanonicalizeCommandTest
END
git checkout -q -- src
for failure in ${failures[@]+"${failures[@]}"}; do
  check "base ${failure#* }" 0 "//$T/${failure% *}" "${failure#* }" < /dev/null
done
echo "RESULT done exit=$code on $RUNNER_OS after ${SECONDS}s"
exit $code
