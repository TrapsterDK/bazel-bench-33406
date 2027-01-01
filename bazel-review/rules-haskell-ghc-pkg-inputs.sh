# Runs the actions that call ghc-pkg with nothing but their listed inputs, as remote execution does.
set -eu
. ../bench/bazel-review/rules-haskell-common.sh
shared=$(realpath ../bench/bazel-review/rules-haskell-only-inputs.sh)
setup rules-haskell-ghc-pkg-inputs
new_test=//tests/ghc_pkg_inputs:ghc_pkg_inputs_test
must_fail "new test without the fix" 'Expected.*settings' test $flags --test_output=errors $new_test

# In 9.10 bin/ghc-pkg of the bindist is the program. In 9.6 on Linux and macOS it is a script with the
# absolute path of the installed GHC, so it can't run anywhere else, whatever the inputs are. The CI uses
# 9.10 without bzlmod. On Windows ghc-pkg.exe of 9.6 is the program, and the CI uses bzlmod there.
if [ "$config" = windows-bindist ]; then
  only_flags=$flags
  prefix='.*~'
  python=python
else
  only_flags="$flags --noenable_bzlmod"
  prefix=
  export GHC_VERSION=9.10.3
  python=python3
fi
target=//tests/library-with-cbits:library-with-cbits
package=tests
. "$shared"
result "only listed inputs, without the fix" "$(only_inputs "without the fix")" "HaskellPackageDatabaseDump, failed, output missing;HaskellRegisterPackage, failed, output missing;"
with_fix
result "only listed inputs, with the fix" "$(only_inputs "with the fix")" "HaskellPackageDatabaseDump, exit 0, output written;HaskellRegisterPackage, exit 0, output written;"
rm -rf "$temp/work" tests/package_databases.bzl
unset GHC_VERSION

must_pass "new test with the fix" test $flags --test_output=errors $new_test
if [ "$config" != windows-bindist ]; then  # On Windows GHC has neither.
  cp ../haskell/toolchain.bzl "$temp/toolchain.bzl"
  sed -i.bak 's/in \["dylib", "so"\]$/in []/' ../haskell/toolchain.bzl
  must_fail "new test without the shared libraries" 'Expected.*\.(so|dylib)' test $flags --test_output=errors $new_test
  sed 's/\["ghc-pkg", "package.cache"/["package.cache"/' "$temp/toolchain.bzl" > ../haskell/toolchain.bzl
  must_fail "new test without lib/bin/ghc-pkg" 'Expected.*lib/bin/ghc-pkg' test $flags --test_output=errors $new_test
  cp "$temp/toolchain.bzl" ../haskell/toolchain.bzl
  rm ../haskell/toolchain.bzl.bak
fi
all_tests //tests/ghc_pkg_inputs/... //tests/library-with-cbits/... //tests/binary-with-lib/... //tests/library-deps/... //tests/binary-simple/... //tests/haskell_cabal_package/... //tests/package-reexport/...
finish
