# Coverage on macOS with the C flags of the link action. The wrapper of the rules fails there on the base too:
# /bin/bash is 3.2, where "${empty[@]}" is an unbound variable with `set -u`.
set -eu
. ../bench/bazel-review/rules-haskell-common.sh
setup rules-haskell-link-compiler-flags
targets="//tests/binary-simple:binary-simple //tests/two-libs:two-libs"
unbound='modules_to_exclude\[@\]: unbound variable'
wrapper=../haskell/private/coverage_wrapper.sh.tpl
env bash --version | head -1
must_fail "coverage without the fix" "$unbound" coverage $flags --test_output=errors $targets
with_fix
must_fail "coverage with the fix" "$unbound" coverage $flags --test_output=errors $targets
sed -i.bak 's/^for m in "${modules_to_exclude\[@\]}"$/for m in ${modules_to_exclude[@]+"${modules_to_exclude[@]}"}/' $wrapper
result "changed lines of the wrapper" "$(diff $wrapper.bak $wrapper | grep -c '^>')" 1
must_pass "coverage with the fix and a wrapper for Bash 3.2" coverage $flags --test_output=all $targets
result "coverage reports" "$(grep -c 'expressions used' "$temp/log" || true)" 1
without_fix
must_pass "coverage without the fix and a wrapper for Bash 3.2" coverage $flags --test_output=all $targets
mv $wrapper.bak $wrapper
finish
