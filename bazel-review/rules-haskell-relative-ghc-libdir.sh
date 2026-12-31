# Checks that GHC gets its libdir by the path in the execroot. Without the fix the new tests
# must fail on paths below the output base; with it, all tests of the workspace must pass.
set -eu
git apply "$(realpath ../bench/bazel-review/rules-haskell-relative-ghc-libdir.patch)"
git diff -- haskell > "$RUNNER_TEMP/fix.patch"
flags="--config=linux-bindist --enable_bzlmod --noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
package=//tests/haskell_cabal_ghcversion_file
status=0
result() { echo "RESULT $1: $2"; [ "$2" = "$3" ] || status=1; }

# Prints what the dynamic linker gets from both libraries.
runpaths() {
  bazel build $flags --output_groups=haskell_transitive_deps "$package:cpp-lib" "$package:cpp-haskell-library" 2>&1 | tail -3
  find -L bazel-bin/tests/haskell_cabal_ghcversion_file -name '*.so' | sort | while read -r so; do
    echo "$1 $so"
    readelf -d "$so" | grep -E 'RUNPATH|RPATH' || echo "no RUNPATH"
    ldd "$so" | grep 'not found' || echo "all libraries found"
  done
}

git apply -R "$RUNNER_TEMP/fix.patch"
cd rules_haskell_tests
for check in \
  "$package:no-resolved-libdir-path|records b'.*/external/" \
  "//tests/cc_wrapper_origin_rpath/...|test_resolved_ghc_libdir_is_relative_to_origin"; do
  target=${check%%|*}
  message=${check#*|}
  rc=0
  bazel test $flags --test_output=errors "$target" > "$RUNNER_TEMP/log" 2>&1 || rc=$?
  tail -60 "$RUNNER_TEMP/log" | cut -c1-600
  if [ "$rc" = 3 ] && grep -q -- "$message" "$RUNNER_TEMP/log"; then
    result "$target without the fix" "expected failure" "expected failure"
  else
    result "$target without the fix" "exit $rc" "expected failure"
  fi
done
runpaths base

git -C .. apply "$RUNNER_TEMP/fix.patch"
rc=0
bazel test $flags --test_output=errors "$package/..." //tests/cc_wrapper_origin_rpath/... || rc=$?
result "new tests with the fix" "exit $rc" "exit 0"
runpaths fix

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
