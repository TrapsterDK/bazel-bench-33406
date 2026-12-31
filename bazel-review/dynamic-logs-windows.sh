source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
patches=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
[ "$RUNNER_OS" = Windows ] && patches=$(cygpath -m "$patches")
target=//src/test/java/com/google/devtools/build/lib/dynamic:DynamicSpawnStrategyTest
runs=${RUNS:-200}
result=0

measure() {
  local label=$1 patch=$2 start code logs count failed
  git checkout -q -- src || exit 1
  [ -z "$patch" ] || git apply "$patches/$patch.patch" || exit 1
  echo "VARIANT $label: $(git diff --shortstat)"
  bz build "$target" || exit 1
  logs=$(bz info bazel-testlogs 2>/dev/null | tr -d '\r')/src/test/java/com/google/devtools/build/lib/dynamic/DynamicSpawnStrategyTest
  rm -rf "$logs"
  start=$SECONDS
  tests --test_output=summary --cache_test_results=no --local_test_jobs=16 --runs_per_test="$runs" "$target" > out.log 2>&1
  code=$?
  tail -n 15 out.log
  count=$(find "$logs" -name test.log | wc -l)
  failed=$(find "$logs" -name test.log -exec grep -lE '^Tests run: .*Failures: ' {} + | wc -l)
  echo "RESULT $label: exit=$code runs=$count failed=$failed wall=$((SECONDS - start))s"
  find "$logs" -name test.log -exec grep -hE -A1 '^[0-9]+\) ' {} + |
    sed -E 's/[0-9a-f]{8}-[0-9a-f-]{27}/UUID/' | grep -v '^--$' | sort | uniq -c
  [ "$count" -eq "$runs" ] || result=1
  if [ "$label" = both ] && [ "$code" -ne 0 ]; then result=1; fi
}

measure master-1 ""
measure pr-33928 dynamic-logs-33928
measure both dynamic-logs-both
measure fix-alone dynamic-logs-fix
measure master-2 ""
exit $result
