# 1. rules_python 2.5.2 warns about each py_binary with an implicit __init__.py: count before and after.
# 2. Two iOS UI tests failed on both sides before. Alternate base and patch to see whether the patch matters.
. "$(dirname "$0")/held16-common.sh"
start=$SECONDS
xcodebuild -version
xcodebuild -downloadComponent metalToolchain
ui="//test/starlark_tests/targets_under_test/ios:ios_test_runner_ui_test_pass //test/starlark_tests/targets_under_test/ios:ios_test_runner_ui_test_with_filter"
warning="is using implicit __init__.py creation"

warnings() {
  local rc=0
  b build --nobuild --lockfile_mode=off //apple/... //tools/... > "$log" 2>&1 || rc=$?
  tail -5 "$log" | cut -c1-600
  grep -F "$warning" "$log" | sort -u > "$RUNNER_TEMP/warnings-$1" || true
  echo "RESULT warnings, $1: $(wc -l < "$RUNNER_TEMP/warnings-$1") targets, exit $rc"
  [ "$rc" = 0 ] || status=1
  bazel $startup shutdown
}

cp MODULE.bazel "$RUNNER_TEMP/MODULE.bazel"
sed -i '' 's/name = "rules_python", version = "1.7.0"/name = "rules_python", version = "2.5.2"/' MODULE.bazel
grep -q '"2.5.2"' MODULE.bazel
warnings base
git apply "$bench/apple-python-init.patch"
warnings patch
cat "$RUNNER_TEMP/warnings-patch"
[ -s "$RUNNER_TEMP/warnings-base" ] || { echo "RESULT warnings: none on base, nothing shown"; status=1; }
! grep -E 'Target @@?//' "$RUNNER_TEMP/warnings-patch" || status=1
git apply -R "$bench/apple-python-init.patch"
cp "$RUNNER_TEMP/MODULE.bazel" MODULE.bazel

one() {
  local rc=0
  [ "$1" = base ] || git apply "$bench/apple-python-init.patch"
  b test --config=ci --keep_going --nocache_test_results --test_output=errors $ui > "$log" 2>&1 || rc=$?
  [ "$1" = base ] || git apply -R "$bench/apple-python-init.patch"
  echo "RESULT round $round, $1: exit $rc"
  grep -E '^//.* (PASSED|FAILED|FLAKY|TIMEOUT|NO STATUS)' "$log" | sed "s/^/RESULT round $round, $1: /" || true
  grep -E 'got stuck|could not be booted|Traceback|ModuleNotFoundError|ImportError' "$log" | sort | uniq -c | head -8 || true
}
# The order changes each round, so a slow first start doesn't always hit the same side.
for round in 1 2 3 4 5 6; do
  # A round took up to 80 minutes before; stop early enough for the job limit.
  [ $((SECONDS - start)) -lt 14400 ] || { echo "RESULT stopped before round $round: out of time"; break; }
  if [ $((round % 2)) = 1 ]; then one base; one patch; else one patch; one base; fi
done
exit "$status"
