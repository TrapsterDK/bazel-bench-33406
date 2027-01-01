# Runs RegexUtilFuzzTest with the change, as a test and then for 20 minutes as a fuzzer.
set -uo pipefail
P=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
. "$P/prefetch-cpu-common.sh"
target=//src/test/java/com/google/devtools/build/lib/util/regex:RegexUtilFuzzTest
code=0
git apply "$P/regex-groups-fix.patch" || exit 1
check "fix RegexUtilFuzzTest" 0 "$target" "" || code=1
bz run "${target}_run" -- --timeout_secs=1200 --fuzzing_output_root="$RUNNER_TEMP/fuzzing" > fuzz.log 2>&1
got=$?
runs=$(grep -oE 'Done [0-9]+ runs' fuzz.log | tail -1 | tr -dc 0-9)
found=$(find "$RUNNER_TEMP/fuzzing/artifacts" -type f | wc -l)
corpus=$(find "$RUNNER_TEMP/fuzzing/corpus" -type f | wc -l)
tail -60 fuzz.log
if [ "$got" != 0 ] || [ "${runs:-0}" -lt 1000 ] || [ "$found" != 0 ]; then code=1; fi
echo "RESULT fuzz exit=$got runs=${runs:-0} corpus=$corpus failing inputs=$found"
echo "RESULT done exit=$code after ${SECONDS}s"
exit $code
