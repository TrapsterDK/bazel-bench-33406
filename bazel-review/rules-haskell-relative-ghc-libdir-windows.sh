# Compares Haskell and Cabal tests on Windows without and with the relative libdir of GHC.
set -eu
git apply "$(cygpath -m "$(realpath ../bench/bazel-review/rules-haskell-relative-ghc-libdir.patch)")"
temp=$(cygpath -m "$RUNNER_TEMP")
git diff -- haskell > "$temp/fix.patch"
flags="--config=windows-bindist --enable_bzlmod --noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
startup="--output_user_root=C:/_bzl"
status=0

run() {
  rc=0
  bazel $startup test $flags --keep_going --test_output=errors \
    //tests/binary-simple/... \
    //tests/binary-with-lib/... \
    //tests/binary-with-sysdeps/... \
    //tests/haskell_cabal_ghcversion_file/... \
    //tests/haskell_cabal_library/... \
    //tests/haskell_module/binary/... > "$temp/log" 2>&1 || rc=$?
  grep -E '^ERROR' "$temp/log" | sort -u | cut -c1-400 | head -20 || true
  tail -40 "$temp/log" | cut -c1-400
  echo "RESULT $1: exit $rc"
}

git apply -R "$temp/fix.patch"
cd rules_haskell_tests
run "tests without the fix"
base=$rc
git -C .. apply "$temp/fix.patch"
run "tests with the fix"
[ "$rc" = 0 ] || status=1
[ "$base" = 0 ] || echo "The base fails too, so compare the two lists."
bazel $startup aquery $flags 'mnemonic("HaskellBuildLibrary|HaskellBuildObject.*", //tests/binary-with-lib/...)' > "$temp/aquery" 2>/dev/null || true
grep -m3 -o -- '-B[^ ,]*' "$temp/aquery" || echo "no -B in the command lines"
bazel $startup shutdown
exit $status
