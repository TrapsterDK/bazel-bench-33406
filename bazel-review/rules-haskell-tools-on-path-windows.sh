# Checks on Windows that a source can name an executable of `tools` in -pgmF.
set -eu
git apply "$(cygpath -m "$(realpath ../bench/bazel-review/rules-haskell-tools-on-path.patch)")"
temp=$(cygpath -m "$RUNNER_TEMP")
git diff -- haskell > "$temp/fix.patch"
flags="--config=windows-bindist --enable_bzlmod --noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
startup="--output_user_root=C:/_bzl"
status=0
result() { echo "RESULT $1: $2"; [ "$2" = "$3" ] || status=1; }

git apply -R "$temp/fix.patch"
cd rules_haskell_tests
rc=0
bazel $startup test $flags //tests/binary-with-tool:binary-with-tool || rc=$?
result "macro test without the change" "exit $rc" "exit 0"
rc=0
bazel $startup test $flags //tests/binary-with-tool:binary-with-tool-on-path > "$temp/log" 2>&1 || rc=$?
tail -20 "$temp/log" | cut -c1-600
if [ "$rc" = 1 ] && grep -q 'copy-source' "$temp/log"; then
  result "new test without the change" "expected failure" "expected failure"
else
  result "new test without the change" "exit $rc" "expected failure"
fi

git -C .. apply "$temp/fix.patch"
rc=0
bazel $startup test $flags --test_output=errors //tests/binary-with-tool/... //tests/binary-simple/... //tests/template-haskell-with-cbits/... || rc=$?
result "tests with the change" "exit $rc" "exit 0"
bazel $startup shutdown
exit $status
