# Checks that hsc2hs still works on Windows, where the GHC bindist is no cross compiler.
set -eu
git apply "$(cygpath -m "$(realpath ../bench/bazel-review/rules-haskell-hsc2hs-cross-compile.patch)")"
temp=$(cygpath -m "$RUNNER_TEMP")
git diff -- haskell > "$temp/fix.patch"
flags="--config=windows-bindist --enable_bzlmod --noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
startup="--output_user_root=C:/_bzl"
status=0
result() { echo "RESULT $1: $2"; [ "$2" = "$3" ] || status=1; }

# Lists what fails, to compare the base with the fix.
run() {
  rc=0
  bazel $startup test $flags --keep_going --test_output=errors //tests/hsc/... //tests/haskell_module/hsc/... //tests/binary-simple/... > "$temp/log" 2>&1 || rc=$?
  grep -E '^(ERROR|FAIL|FAILED|TIMEOUT)|(FAILED|TIMEOUT|NO STATUS) ' "$temp/log" | sort -u | cut -c1-400 | sed "s/^/$1: /" | head -60 || true
  tail -30 "$temp/log" | cut -c1-400
}

git apply -R "$temp/fix.patch"
cd rules_haskell_tests
run base
echo "RESULT tests without the change: exit $rc"
git -C .. apply "$temp/fix.patch"
run fix
result "tests with the change" "exit $rc" "exit 0"
bazel $startup shutdown
exit $status
