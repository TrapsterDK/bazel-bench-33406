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

# The flags of GHC are only in files. Counts the ones for GHC and for Cabal, and those with a
# libdir in the execroot.
libdir_flags() {
  bin=$(bazel $startup info $flags bazel-bin 2>/dev/null | tr -d '\r')
  find "$bin/tests/binary-with-lib" -name 'compile_flags_*' > "$temp/ghc"
  find "$bin/tests/haskell_cabal_ghcversion_file" -name '*_cabal_wrapper_args.json' > "$temp/cabal"
  ghc=$(wc -l < "$temp/ghc")
  cabal=$(wc -l < "$temp/cabal")
  ghc_libdir=$(tr '\n' '\0' < "$temp/ghc" | xargs -0 -r grep -l -E '^-Bexternal/.*lib' | wc -l)
  cabal_libdir=$(tr '\n' '\0' < "$temp/cabal" | xargs -0 -r grep -l -E '"-B\$EXECROOT/external/[^"]*lib"' | wc -l)
  tr '\n' '\0' < "$temp/ghc" | xargs -0 -r grep -h -E '^-B' | sort -u | head -3 || true
  echo "RESULT libdir flag $1: $ghc_libdir of $ghc files for GHC, $cabal_libdir of $cabal for Cabal"
  [ "$ghc" -gt 0 ] && [ "$cabal" -gt 0 ] || status=1
}

git apply -R "$temp/fix.patch"
cd rules_haskell_tests
run "tests without the fix"
base=$rc
libdir_flags "without the fix"
[ "$ghc_libdir$cabal_libdir" = 00 ] || status=1
git -C .. apply "$temp/fix.patch"
run "tests with the fix"
[ "$rc" = 0 ] || status=1
[ "$base" = 0 ] || echo "The base fails too, so compare the two lists."
libdir_flags "with the fix"
[ "$ghc_libdir" = "$ghc" ] && [ "$cabal_libdir" = "$cabal" ] || status=1
bazel $startup shutdown
exit $status
