# Checks that the C file which GHC compiles when it links a binary gets the C flags of the toolchain.
# On Linux and macOS a wrapper refuses to compile a C file without -DFROM_TOOLCHAIN, a flag that the
# Bazel C++ toolchain has.
set -eu
. ../bench/bazel-review/rules-haskell-common.sh
setup rules-haskell-link-compiler-flags
new_test=//tests/binary-simple:link-compiler-flags-test
if [ "$config" = windows-bindist ]; then
  # GHC's own mingw toolchain may have no C flags, and then there is nothing to compare.
  run_bazel test $flags --test_output=errors $new_test
  grep -E 'but got' "$temp/log" | cut -c1-500 || true
  echo "RESULT new test without the fix: exit $rc"
  with_fix
else
  must_fail "new test without the fix" 'Expected.*but got.*-optc' test $flags --test_output=errors $new_test
  must_pass "binary with the normal compiler, without the fix" build $flags //tests/binary-simple:binary-simple
  cat > "$temp/strict-cc" <<CC
#!/bin/bash
args=()
for arg; do
  if [[ \$arg == @* && -f \${arg#@} ]]; then
    while IFS= read -r line; do args+=("\$line"); done < "\${arg#@}"
  else
    args+=("\$arg")
  fi
done
all=" \${args[*]//\"/} "
if [[ \$all == *" -c "* && \$all =~ \.c\ && \$all != *" -DFROM_TOOLCHAIN "* ]]; then
  echo "strict-cc: C file compiled without the flags of the toolchain" >&2
  exit 1
fi
exec $(command -v gcc) "\$@"
CC
  chmod +x "$temp/strict-cc"
  strict="--repo_env=CC=$temp/strict-cc --repo_env=BAZEL_CONLYOPTS=-DFROM_TOOLCHAIN"
  must_fail "binary with the strict compiler, without the fix" 'strict-cc: C file' build $flags $strict //tests/binary-simple:binary-simple
  if grep -q 'HaskellLinkBinary.*failed' "$temp/log"; then where=HaskellLinkBinary; else where="another action"; fi
  result "action that failed" "$where" HaskellLinkBinary
  with_fix
  must_pass "binary with the strict compiler, with the fix" test $flags $strict --test_output=errors //tests/binary-simple:binary-simple
  # The C flags include the coverage flags of the toolchain here.
  must_pass "coverage with the fix" coverage $flags --test_output=errors //tests/binary-simple:binary-simple //tests/two-libs/...
fi
must_pass "new test with the fix" test $flags --test_output=errors $new_test
all_tests //tests/binary-simple/... //tests/binary-with-lib/... //tests/binary-with-compiler-flags/... //tests/binary-with-link-flags/... //tests/library-with-cbits/... //tests/haskell_module/binary/...
finish
