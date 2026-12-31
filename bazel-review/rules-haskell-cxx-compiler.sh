# Checks which compiler GHC runs for C++ files. On Linux g++ is hidden after GHC is installed: the
# Bazel C++ toolchain is gcc, which also compiles C++, so nothing needs g++.
set -eu
. ../bench/bazel-review/rules-haskell-common.sh
setup rules-haskell-cxx-compiler
new_test=//tests/library-with-cbits:cxx-compiler-test
must_fail "new test without the fix" 'cc.wrapper.*but got "None"' test $flags --test_output=errors $new_test

if [ "$config" = linux-bindist ]; then
  mkdir tests/cxx_demo
  cat > tests/cxx_demo/BUILD.bazel <<'BUILD'
load("@rules_haskell//haskell:cabal.bzl", "haskell_cabal_library")
load("@rules_haskell//haskell:defs.bzl", "haskell_library", "haskell_test")

package(default_testonly = 1)

haskell_cabal_library(
    name = "cxx-demo",
    srcs = ["CabalCxx.hs", "answer.cpp", "cxx-demo.cabal"],
    version = "0.1",
    deps = ["//tests/hackage:base"],
)

haskell_library(
    name = "splice",
    srcs = ["SpliceCxx.hs"],
    deps = [
        "//tests/hackage:base",
        "//tests/hackage:template-haskell",
    ],
)

haskell_test(
    name = "test",
    srcs = ["Main.hs"],
    deps = [
        ":cxx-demo",
        ":splice",
        "//tests/hackage:base",
    ],
)
BUILD
  cat > tests/cxx_demo/cxx-demo.cabal <<'CABAL'
cabal-version: 2.2
name: cxx-demo
version: 0.1
build-type: Simple

library
  build-depends: base
  default-language: Haskell2010
  exposed-modules: CabalCxx
  cxx-sources: answer.cpp
CABAL
  cat > tests/cxx_demo/answer.cpp <<'CPP'
template <int n> int value() { return n; }
extern "C" int cabal_answer() { return value<42>(); }
CPP
  cat > tests/cxx_demo/CabalCxx.hs <<'HS'
module CabalCxx where

foreign import ccall "cabal_answer" cabalAnswer :: IO Int
HS
  cat > tests/cxx_demo/SpliceCxx.hs <<'HS'
{-# LANGUAGE TemplateHaskell #-}

module SpliceCxx where

import Language.Haskell.TH.Syntax

do
  addForeignSource LangCxx "template <int n> int value() { return n; }\nextern \"C\" int splice_answer() { return value<43>(); }\n"
  return []

foreign import ccall "splice_answer" spliceAnswer :: IO Int
HS
  cat > tests/cxx_demo/Main.hs <<'HS'
module Main where

import CabalCxx
import Control.Monad (unless)
import SpliceCxx

main :: IO ()
main = do
  answers <- sequence [cabalAnswer, spliceAnswer]
  unless (answers == [42, 43]) (fail (show answers))
HS
  must_pass "demo without the fix, g++ is there" test $flags --test_output=errors //tests/cxx_demo:test
  ghc=$(bazel info $flags output_base 2> /dev/null)/external
  find -L "$ghc" -maxdepth 5 -path '*ghc_linux_amd64*' -name settings -exec grep -H 'C++ compiler command' {} + | sed 's/.*external/external/' || true

  hidden=$RUNNER_TEMP/hidden
  mkdir "$hidden"
  sudo find /usr/bin /usr/local/bin -maxdepth 1 \( -name '*g++*' -o -name '*clang++*' -o -name c++ \) -exec mv {} "$hidden/" \;
  ls "$hidden" | tr '\n' ' '
  echo
  # A changed source makes sure that nothing comes from the first build.
  echo '// again' >> tests/cxx_demo/answer.cpp
  echo '-- again' >> tests/cxx_demo/SpliceCxx.hs
  for target in cxx-demo splice; do
    must_fail "$target without the fix, g++ is hidden" 'could not execute.*\+\+' build $flags //tests/cxx_demo:$target
  done
  with_fix
  must_pass "demo with the fix, g++ is hidden" test $flags --test_output=errors //tests/cxx_demo:test
  sudo find "$hidden" -mindepth 1 -exec mv {} /usr/bin/ \;
  rm -r tests/cxx_demo
else
  with_fix
fi
must_pass "new test with the fix" test $flags --test_output=errors $new_test
all_tests //tests/library-with-cbits/... //tests/haskell_cabal_binary/... //tests/haskell_cabal_package/... //tests/cabal-toolchain-flags/... //tests/binary-simple/... //tests/haskell_doctest/...
finish
