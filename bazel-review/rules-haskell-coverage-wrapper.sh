# The coverage wrapper under Bash 3.2 of macOS, where "${empty[@]}" is an unbound variable with `set -u`.
# Linux shows that nothing changes with a newer Bash, and runs shellcheck. Then the same with the C flags of the link action.
set -eu
link_patch=$(realpath ../bench/bazel-review/rules-haskell-link-compiler-flags.patch)
. ../bench/bazel-review/rules-haskell-common.sh
setup rules-haskell-coverage-wrapper-bash-3
# All tests of the rules that check their coverage.
targets="//tests/binary-simple:binary-simple //tests/binary-custom-main:binary-custom-main //tests/library-with-sysdeps:bin //tests/two-libs:two-libs //tests/two-same-file:one //tests/two-same-file:two"
env bash --version | head -1
all_coverage() {
  must_pass "$1" coverage $flags --keep_going --test_output=all $targets
  grep -E '^//tests/.* (PASSED|FAILED|NO STATUS|TIMEOUT)|unbound variable|Inadequate|^==>|^hpc' "$temp/log" | cut -c1-400 || true
  result "$1, text and html reports" "$(grep -c 'expressions used' "$temp/log" || true) and $(grep -c 'COVERAGE REPORT BELOW' "$temp/log" || true)" "3 and 3"
}
if [ "$config" = macos-bindist ]; then
  must_fail "coverage without the fix" 'modules_to_exclude\[@\]: unbound variable' coverage $flags --keep_going --test_output=errors $targets
  grep -E '^//tests/.* (PASSED|FAILED)' "$temp/log" || true
else
  all_coverage "coverage without the fix"
fi
with_fix
if [ "$config" = linux-bindist ]; then
  shellcheck --version | sed -n 2p
  rc=0
  shellcheck ../haskell/private/coverage_wrapper.sh.tpl || rc=$?
  result "shellcheck with the fix" "exit $rc" "exit 0"
fi
all_coverage "coverage with the fix"
git -C .. apply "$link_patch"
all_coverage "coverage with the fix and the C flags when linking"
finish
