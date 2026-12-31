# Checks on Windows that GHC gets the library directories of the cc toolchain when it compiles, and that
# Template Haskell and plugins still work with them.
set -eu
git apply "$(cygpath -m "$(realpath ../bench/bazel-review/rules-haskell-th-cc-linker-flags.patch)")"
temp=$(cygpath -m "$RUNNER_TEMP")
git diff -- haskell > "$temp/fix.patch"
flags="--config=windows-bindist --enable_bzlmod --noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
startup="--output_user_root=C:/_bzl"
status=0
result() { echo "RESULT $1: $2"; [ "$2" = "$3" ] || status=1; }

# Lists what fails, to compare the base with the fix.
run() {
  rc=0
  bazel $startup test $flags --keep_going --test_output=errors //tests/template-haskell-with-cbits/... //tests/binary-with-plugin/... //tests/haskell_module/th/... //tests/haskell_module/plugin/... //tests/binary-simple/... //tests/binary-with-lib/... > "$temp/log" 2>&1 || rc=$?
  grep -E '^(ERROR|FAIL|FAILED|TIMEOUT)|(FAILED|TIMEOUT|NO STATUS) ' "$temp/log" | sort -u | cut -c1-400 | sed "s/^/$1: /" | head -60 || true
  tail -30 "$temp/log" | cut -c1-400
}

git apply -R "$temp/fix.patch"
cd rules_haskell_tests
rc=0
bazel $startup test $flags --test_output=errors //tests/template-haskell-with-cbits:compile-library-directories > "$temp/log" 2>&1 || rc=$?
tail -20 "$temp/log" | cut -c1-600
if [ "$rc" = 3 ] && grep -q 'Expected.*-optl-L/library/directory' "$temp/log"; then
  result "new test without the fix" "expected failure" "expected failure"
else
  result "new test without the fix" "exit $rc" "expected failure"
fi

git -C .. apply "$temp/fix.patch"
run fix
result "tests with the fix" "exit $rc" "exit 0"
if [ "$rc" != 0 ]; then
  # The new test fails here too.
  git -C .. apply -R "$temp/fix.patch"
  run base
fi
bazel $startup shutdown
exit $status
