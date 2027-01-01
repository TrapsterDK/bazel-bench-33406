# Checks that the C file which GHC compiles when it links a binary gets the C flags of the toolchain.
# On Linux and macOS a wrapper refuses to compile a C file without -DFROM_TOOLCHAIN, a flag that the
# Bazel C++ toolchain has. There it also links the same binary twice with each kind of C flags: both must be
# equal and have no path of GHC's temporary directory, where a program with coverage writes .gcda files.
set -eu
wrapper_patch=$(realpath ../bench/bazel-review/rules-haskell-coverage-wrapper-bash-3.patch)
. ../bench/bazel-review/rules-haskell-common.sh
setup rules-haskell-link-compiler-flags
new_test=//tests/binary-simple:link-compiler-flags-test
coverage_test=//tests/binary-simple:no-cc-coverage-flags-test

mkdir tests/link_twice
cat > tests/link_twice/BUILD.bazel <<'BUILD'
load("@rules_haskell//haskell:defs.bzl", "haskell_binary")

haskell_binary(
    name = "program",
    testonly = True,
    srcs = ["Main.hs"],
    deps = ["//tests/hackage:base"],
)
BUILD
echo 'main = putStrLn "ok"' > tests/link_twice/Main.hs
# Without a sandbox, where GHC could have the same process ID each time. Prints what the two binaries are like.
twice() {
  local i bin out
  for i in 1 2; do
    bazel clean > /dev/null 2>&1
    bazel build $flags --spawn_strategy=local "$@" //tests/link_twice:program > "$temp/log" 2>&1 || { tail -30 "$temp/log" | cut -c1-500 >&2; echo "build failed"; return; }
    bin=$(bazel info $flags "$@" bazel-bin 2> /dev/null)
    rm -f "$temp/program$i"
    cp "$bin/tests/link_twice/program" "$temp/program$i"
  done
  if cmp -s "$temp/program1" "$temp/program2"; then out=equal; else out=different; fi
  if LC_ALL=C grep -qaE '/ghc[0-9]+_(tmp_)?[0-9]+/' "$temp/program1"; then out="$out, temporary path"; fi
  touch "$temp/marker"
  [ "$("$bin/tests/link_twice/program")" = ok ] || out="$out, does not run"
  if find /tmp/ "${TMPDIR:-/tmp}/" "$RUNNER_TEMP" -name '*.gcda' -newer "$temp/marker" 2> /dev/null | grep -q .; then out="$out, writes .gcda"; fi
  echo "$out"
}
coverage="--collect_code_coverage --instrumentation_filter=//tests/link_twice"
links() {
  echo "fastbuild: $(twice); opt: $(twice -c opt); dbg: $(twice -c dbg); coverage: $(twice $coverage)"
}
good="fastbuild: equal; opt: equal; dbg: equal; coverage: equal"

must_fail "new test without the fix" 'Expected.*but got.*-optc' test $flags --test_output=errors $new_test
if [ "$config" = windows-bindist ]; then
  with_fix
else
  result "two links without the fix" "$(links)" "$good"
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
  result "two links with the fix" "$(links)" "$good"
  # The flags alone, without -g0 and without #2566: this must find the difference.
  sed -i.bak '/-optc-g0/d' ../haskell/private/actions/link.bzl
  result "removed lines" "$(diff ../haskell/private/actions/link.bzl.bak ../haskell/private/actions/link.bzl | grep -c '^<')" 1
  git show HEAD:haskell/cc.bzl > "$temp/cc.bzl"
  cp ../haskell/cc.bzl "$temp/cc.bzl.fix"
  cp "$temp/cc.bzl" ../haskell/cc.bzl
  result "two links with only the flags differ" "$(links | sed 's/different[^;]*/different/g')" "fastbuild: equal; opt: equal; dbg: different; coverage: different"
  cp "$temp/cc.bzl.fix" ../haskell/cc.bzl
  mv ../haskell/private/actions/link.bzl.bak ../haskell/private/actions/link.bzl

  # The wrapper of the rules needs #2587 for Bash 3.2 on macOS.
  git -C .. apply "$wrapper_patch"
  must_pass "coverage with the fix" coverage $flags --keep_going --test_output=all //tests/binary-simple:binary-simple //tests/binary-custom-main:binary-custom-main //tests/library-with-sysdeps:bin //tests/two-libs:two-libs //tests/two-same-file:one //tests/two-same-file:two
  result "text and html reports" "$(grep -c 'expressions used' "$temp/log" || true) and $(grep -c 'COVERAGE REPORT BELOW' "$temp/log" || true)" "3 and 3"
  git -C .. apply -R "$wrapper_patch"
fi
rm -r tests/link_twice
must_pass "new tests with the fix" test $flags --test_output=errors $new_test $coverage_test
all_tests //tests/binary-simple/... //tests/binary-with-lib/... //tests/binary-with-compiler-flags/... //tests/binary-with-link-flags/... //tests/library-with-cbits/... //tests/haskell_module/binary/...
finish
