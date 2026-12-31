# Builds two Cabal packages that need an older xhtml than the one GHC ships, one
# through a haskell_cabal_library and one through a haskell_library.
# Without the fix both must miss the module; with it, they and the other Cabal tests must pass.
set -eu
git apply "$(realpath ../bench/bazel-review/rules-haskell-cabal-dependency-version.patch)"
fix="haskell/cabal.bzl haskell/private/haskell_impl.bzl haskell/providers.bzl"
git diff -- $fix > "$RUNNER_TEMP/fix.patch"
package=//tests/haskell_cabal_dependency_version
flags="--config=linux-bindist --enable_bzlmod --noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
status=0
result() { echo "RESULT $1: $2"; [ "$2" = "$3" ] || status=1; }

git apply -R "$RUNNER_TEMP/fix.patch"
cd rules_haskell_tests
for target in user binary; do
  rc=0
  bazel build $flags "$package:$target" > "$RUNNER_TEMP/log" 2>&1 || rc=$?
  tail -40 "$RUNNER_TEMP/log" | cut -c1-1000
  if [ "$rc" != 0 ] && grep -q 'Could not \(find\|load\) module.*Vendored' "$RUNNER_TEMP/log"; then
    result "$target without the fix" "no module Vendored" "no module Vendored"
  else
    result "$target without the fix" "exit $rc, no message about Vendored" "no module Vendored"
  fi
done

git -C .. apply "$RUNNER_TEMP/fix.patch"
rc=0
bazel build $flags "$package:user" "$package:binary" || rc=$?
result "user and binary with the fix" "exit $rc" "exit 0"
if [ "$rc" = 0 ]; then
  result "output of binary" "$(bazel run $flags "$package:binary" 2>/dev/null)" vendored
fi

rc=0
bazel test $flags --keep_going --test_output=errors \
  //tests/haskell_cabal_dependency_version/... \
  //tests/haskell_cabal_binary/... \
  //tests/haskell_cabal_datafiles/... \
  //tests/haskell_cabal_doctest/... \
  //tests/haskell_cabal_empty_library/... \
  //tests/haskell_cabal_ghcversion_file/... \
  //tests/haskell_cabal_indirect_link/... \
  //tests/haskell_cabal_library/... \
  //tests/haskell_cabal_library_depends_on_haskell_library/... \
  //tests/haskell_cabal_library_sublibrary_name/... \
  //tests/haskell_cabal_package/... \
  //tests/haskell_cabal_reproducibility/... \
  //tests/cabal-toolchain-flags/... \
  //tests/cabal_binary_th/... \
  //tests/haddock/... \
  //tests/haddock_protobuf/... \
  //tests/haskell_proto_simple/... \
  //tests/package-name/... \
  //tests/stack-snapshot-deps/... \
  //tests/stackage_sublibrary/... || rc=$?
result "Cabal and stack tests with the fix" "exit $rc" "exit 0"
bazel shutdown
exit $status
