# Runs only the tests of the Cabal package with a GHC bindist, normally and with profiling.
# no-resolved-libdir-path must fail without the fix in both modes.
set -eu
git apply "$(realpath ../bench/bazel-review/rules-haskell-relative-ghc-libdir.patch)"
git diff -- haskell > "$RUNNER_TEMP/fix.patch"
flags="--config=linux-bindist --enable_bzlmod --noannounce_rc --color=no --curses=no --show_progress_rate_limit=60 --test_output=errors"
filter=-requires_dynamic,-skip_profiling
package=//tests/haskell_cabal_ghcversion_file
status=0
result() { echo "RESULT $1: $2"; [ "$2" = "$3" ] || status=1; }
run() {
  rc=0
  bazel test $flags "$@" > "$RUNNER_TEMP/log" 2>&1 || rc=$?
  tail -50 "$RUNNER_TEMP/log" | cut -c1-600
}
without() {
  if [ "$rc" = 3 ] && grep -q "$2 records b'.*/external/" "$RUNNER_TEMP/log"; then rc="expected failure"; fi
  result "no-resolved-libdir-path without the fix, $1" "$rc" "expected failure"
}
cd rules_haskell_tests
git -C .. apply -R "$RUNNER_TEMP/fix.patch"
run "$package:no-resolved-libdir-path"
without normal 'Lib\.hi'
run -c dbg "$package:no-resolved-libdir-path"
without profiling 'Lib\.p_hi'
git -C .. apply "$RUNNER_TEMP/fix.patch"
run "$package/..."
result "new tests with the fix, normal" "exit $rc" "exit 0"
run -c dbg --build_tag_filters=$filter --test_tag_filters=$filter "$package/..."
result "new tests with the fix, profiling" "exit $rc" "exit 0"
bazel shutdown
exit $status
