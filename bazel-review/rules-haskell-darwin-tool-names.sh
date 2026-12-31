# Builds Haskell and Cabal libraries on macOS with cc toolchains whose archiver has no otool and
# install_name_tool beside it: the Xcode toolchain of apple_support, and an LLVM toolchain.
# Both must fail without the fix and pass with it. The base patch holds two open pull requests
# that these toolchains need first.
set -eu
bench=$(realpath ../bench/bazel-review)
git apply "$bench/rules-haskell-darwin-tool-names-base.patch"
git add -A
git apply "$bench/rules-haskell-darwin-tool-names.patch"
git diff -- haskell > "$RUNNER_TEMP/fix.patch"
flags="--config=macos-bindist --enable_bzlmod --noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
status=0
result() { echo "RESULT $1: $2"; [ "$2" = "$3" ] || status=1; }

# Writes a package with a library, a binary and a Cabal library.
sources() {
  mkdir -p "$1"
  cat > "$1/BUILD.bazel" <<'BUILD'
load("@rules_haskell//haskell:cabal.bzl", "haskell_cabal_library")
load("@rules_haskell//haskell:defs.bzl", "haskell_binary", "haskell_library", "haskell_toolchain_library")

haskell_toolchain_library(name = "base")

haskell_library(
    name = "lib",
    srcs = ["Lib.hs"],
    deps = [":base"],
)

haskell_binary(
    name = "bin",
    srcs = ["Main.hs"],
    deps = [
        ":base",
        ":lib",
    ],
)

haskell_cabal_library(
    name = "cabal",
    srcs = [
        "Cabal.hs",
        "cabal.cabal",
    ],
    version = "0.1",
    deps = [":base"],
)
BUILD
  printf 'module Lib where\n\nanswer :: Int\nanswer = 42\n' > "$1/Lib.hs"
  printf 'module Main where\n\nimport Lib\n\nmain :: IO ()\nmain = print answer\n' > "$1/Main.hs"
  printf 'module Cabal where\n\nanswer :: Int\nanswer = 42\n' > "$1/Cabal.hs"
  cat > "$1/cabal.cabal" <<'CABAL'
cabal-version: 1.12
name: cabal
version: 0.1
build-type: Simple

library
  exposed-modules: Cabal
  build-depends: base
  default-language: Haskell2010
CABAL
}

# Builds each target alone, so that one failure doesn't hide another.
build_all() {
  label=$1 expected=$2 prefix=$3
  shift 3
  for target in lib bin cabal; do
    rc=0
    bazel build "$@" "$prefix:$target" > "$RUNNER_TEMP/log" 2>&1 || rc=$?
    if [ "$rc" = 0 ]; then
      outcome=pass
      tail -5 "$RUNNER_TEMP/log" | cut -c1-400
    else
      outcome="another failure"
      tools='(otool|install_name_tool|libtool|bin/ar|cc_toolchain[^ ]*/ar)'
      if grep -E "$tools" "$RUNNER_TEMP/log" | grep -qE 'does not exist|could not execute|o such file|must be specified|nknown argument'; then
        outcome=fail
      fi
      grep -nE "$tools|rror:" "$RUNNER_TEMP/log" | cut -c1-500 | head -20 || true
      tail -25 "$RUNNER_TEMP/log" | cut -c1-500
    fi
    result "$label: $target" "$outcome" "$expected"
  done
}

sources rules_haskell_tests/tests/darwin_tools
xcode="--repo_env=BAZEL_USE_CPP_ONLY_TOOLCHAIN=0 --extra_toolchains=@local_config_apple_cc_toolchains//:all"
llvm=$RUNNER_TEMP/llvm
sources "$llvm"
cat > "$llvm/MODULE.bazel" <<MODULE
bazel_dep(name = "rules_haskell", version = "1.0")
local_path_override(module_name = "rules_haskell", path = "$PWD")

bazel_dep(name = "llvm", version = "0.8.26")
register_toolchains("@llvm//toolchain:all")
MODULE
echo 9.3.1 > "$llvm/.bazelversion"
llvm_flags="--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"

git apply -R "$RUNNER_TEMP/fix.patch"
(cd "$llvm" && build_all "LLVM without the fix" fail // $llvm_flags; exit $status) || status=1
cd rules_haskell_tests
build_all "Xcode without the fix" fail //tests/darwin_tools $flags $xcode

git -C .. apply "$RUNNER_TEMP/fix.patch"
(cd "$llvm" && build_all "LLVM with the fix" pass // $llvm_flags && bazel shutdown; exit $status) || status=1
build_all "Xcode with the fix" pass //tests/darwin_tools $flags $xcode
rm -r tests/darwin_tools

rc=0
bazel test $flags --keep_going --test_output=errors //... > "$RUNNER_TEMP/log" 2>&1 || rc=$?
grep -E '^(ERROR|FAIL|FAILED|TIMEOUT)|(FAILED|TIMEOUT|NO STATUS) ' "$RUNNER_TEMP/log" | sort -u | cut -c1-400 | head -80 || true
grep darwin_tool_test "$RUNNER_TEMP/log" | tail -1 || true
tail -30 "$RUNNER_TEMP/log" | cut -c1-400
result "all tests with the default toolchain and the fix" "exit $rc" "exit 0"
if [ "$rc" != 0 ]; then
  # Shows which of the failures the base has too.
  git -C .. apply -R "$RUNNER_TEMP/fix.patch"
  bazel test $flags --keep_going //... > "$RUNNER_TEMP/base.log" 2>&1 || true
  grep -E '^(ERROR|FAIL|FAILED|TIMEOUT)|(FAILED|TIMEOUT|NO STATUS) ' "$RUNNER_TEMP/base.log" | sort -u | cut -c1-400 | sed 's/^/base: /' | head -80 || true
fi
bazel shutdown
exit $status
