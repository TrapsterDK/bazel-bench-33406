# Checks that a source can name an executable of `tools` in -pgmF. Without the change GHC must
# not find it; with it, all tests of the workspace must pass.
set -eu
git apply "$(realpath ../bench/bazel-review/rules-haskell-tools-on-path.patch)"
git diff -- haskell > "$RUNNER_TEMP/fix.patch"
flags="--config=linux-bindist --enable_bzlmod --noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
status=0
result() { echo "RESULT $1: $2"; [ "$2" = "$3" ] || status=1; }

git apply -R "$RUNNER_TEMP/fix.patch"
cd rules_haskell_tests
rc=0
bazel test $flags //tests/binary-with-tool:binary-with-tool > "$RUNNER_TEMP/log" 2>&1 || rc=$?
result "macro test without the change" "exit $rc" "exit 0"
rc=0
bazel test $flags //tests/binary-with-tool:binary-with-tool-on-path > "$RUNNER_TEMP/log" 2>&1 || rc=$?
tail -20 "$RUNNER_TEMP/log" | cut -c1-600
if [ "$rc" = 1 ] && grep -q 'could not execute: copy-source' "$RUNNER_TEMP/log"; then
  result "new test without the change" "expected failure" "expected failure"
else
  result "new test without the change" "exit $rc" "expected failure"
fi

git -C .. apply "$RUNNER_TEMP/fix.patch"
rc=0
bazel test $flags --test_output=errors //tests/binary-with-tool/... || rc=$?
result "tool tests with the change" "exit $rc" "exit 0"

rc=0
bazel test $flags --keep_going --test_output=errors //... > "$RUNNER_TEMP/log" 2>&1 || rc=$?
grep -E '^(ERROR|FAIL|FAILED|TIMEOUT)|(FAILED|TIMEOUT|NO STATUS) ' "$RUNNER_TEMP/log" | sort -u | cut -c1-400 | head -80 || true
tail -30 "$RUNNER_TEMP/log" | cut -c1-400
result "all tests with the fix" "exit $rc" "exit 0"
if [ "$rc" != 0 ]; then
  # Shows which of the failures the base has too.
  git -C .. apply -R "$RUNNER_TEMP/fix.patch"
  bazel test $flags --keep_going //... > "$RUNNER_TEMP/base.log" 2>&1 || true
  grep -E '^(ERROR|FAIL|FAILED|TIMEOUT)|(FAILED|TIMEOUT|NO STATUS) ' "$RUNNER_TEMP/base.log" | sort -u | cut -c1-400 | sed 's/^/base: /' | head -80 || true
fi
bazel shutdown
exit $status
