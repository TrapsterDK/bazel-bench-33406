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

# Writes a package with a library, a binary and a Cabal library. The binary and the Cabal library
# take extra options.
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
    ghcopts = [GHCOPTS],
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
    cabalopts = [CABALOPTS],
    version = "0.1",
    deps = [":base"],
)
BUILD
  sed -i.bak -e "s|GHCOPTS|$2|" -e "s|CABALOPTS|$3|" "$1/BUILD.bazel"
  rm "$1/BUILD.bazel.bak"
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

# check <what> <"pass", or the text of the expected failure> <bazel arguments>
check() {
  what=$1 expected=$2
  shift 2
  rc=0
  bazel build --verbose_failures "$@" > "$RUNNER_TEMP/log" 2>&1 || rc=$?
  if [ "$rc" = 0 ]; then
    result "$what" pass "$expected"
  elif [ "$expected" != pass ] && grep -qE -- "$expected" "$RUNNER_TEMP/log"; then
    grep -E -- "$expected" "$RUNNER_TEMP/log" | cut -c1-500 | head -3 || true
    result "$what" "the expected failure" "the expected failure"
  else
    grep -vE 'CalledProcessError|^ +[~^]+$|^(Loading|Analyzing|Computing)' "$RUNNER_TEMP/log" | tail -60 | cut -c1-500 || true
    result "$what" "another failure" "$expected"
  fi
}

# A workspace that does not get through the analysis says nothing about the change.
analyzed() {
  bazel build --nobuild "$@" > "$RUNNER_TEMP/log" 2>&1
}
setup_failed() {
  grep -vE '^(Loading|Analyzing|Computing)' "$RUNNER_TEMP/log" | tail -40 | cut -c1-600
  echo "RESULT setup: the $1 workspace is broken, nothing was tested"
  exit 1
}

sources rules_haskell_tests/tests/darwin_tools "" ""
xcode="--repo_env=BAZEL_USE_CPP_ONLY_TOOLCHAIN=0 --extra_toolchains=@local_config_apple_cc_toolchains//:all"
llvm=$RUNNER_TEMP/llvm
# The rules do not pass the SDK of the toolchain when GHC compiles the main function or to Cabal.
# Those are other faults, so the targets name an SDK themselves.
sdk=$(xcrun --sdk macosx --show-sdk-path)
[ -d "$sdk/usr/include/ffi" ] || { echo "RESULT setup: no ffi headers in the SDK $sdk, nothing was tested"; exit 1; }
sources "$llvm" \
  "\"-optc-isysroot\", \"-optc$sdk\", \"-optc-I$sdk/usr/include/ffi\"" \
  "\"--ghc-option=-optc-isysroot\", \"--ghc-option=-optc$sdk\", \"--ghc-option=-optl-isysroot\", \"--ghc-option=-optl$sdk\""
cat > "$llvm/MODULE.bazel" <<MODULE
bazel_dep(name = "rules_haskell", version = "1.0")
local_path_override(module_name = "rules_haskell", path = "$PWD")

# Does not need a file that Bazel 8 removed.
bazel_dep(name = "rules_sh", version = "0.5.0")
bazel_dep(name = "llvm", version = "0.8.26")
register_toolchains("@llvm//toolchain:all")
MODULE
# The toolchain has llvm-ar, llvm-otool and llvm-install-name-tool, but not among its files, so a
# sandbox hides them.
llvm_flags="--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
llvm_local="$llvm_flags --spawn_strategy=local"

cd rules_haskell_tests
analyzed $flags $xcode //tests/darwin_tools:all || setup_failed Xcode
cd "$llvm"
# The rules use 7.6.0, which the llvm module refuses. 7.7.3 is the closest that it accepts, but its
# authors recommend Bazel 8.
bazel_version=
for version in 7.7.3 8.9.0; do
  echo "$version" > .bazelversion
  if analyzed $llvm_local //:all; then bazel_version=$version; break; fi
  grep -E 'rror' "$RUNNER_TEMP/log" | head -5 | cut -c1-500 || true
  bazel shutdown || true
done
[ -n "$bazel_version" ] || setup_failed LLVM
echo "RESULT setup: both workspaces are fine, LLVM with Bazel $bazel_version"

cd "$OLDPWD"
git -C .. apply -R "$RUNNER_TEMP/fix.patch"
tool='(otool|install_name_tool)'
llvm_fault="-static option: must be specified|(could not execute|o such file|does not exist).*/$tool|/$tool.*(o such file|does not exist)"
for target in lib bin cabal; do
  cd "$llvm"
  check "LLVM without the fix: $target" "$llvm_fault" $llvm_local "//:$target"
  cd "$OLDPWD"
  xcode_fault='local_config_apple_cc/ar: No such file or directory'
  [ "$target" != cabal ] || xcode_fault="Cannot find the program 'ar'"
  check "Xcode without the fix: $target" "$xcode_fault" $flags $xcode "//tests/darwin_tools:$target"
done

git -C .. apply "$RUNNER_TEMP/fix.patch"
for target in lib bin cabal; do
  cd "$llvm"
  check "LLVM with the fix: $target" pass $llvm_local "//:$target"
  cd "$OLDPWD"
  check "Xcode with the fix: $target" pass $flags $xcode "//tests/darwin_tools:$target"
done
cd "$llvm"
rc=0
bazel build $llvm_flags --spawn_strategy=sandboxed //:lib > "$RUNNER_TEMP/log" 2>&1 || rc=$?
grep -E 'llvm-(ar|otool|install-name-tool)' "$RUNNER_TEMP/log" | cut -c1-400 | head -5 || true
echo "INFO LLVM with the fix in a sandbox: exit $rc"
bazel shutdown
cd "$OLDPWD"

rc=0
bazel test $flags $xcode --test_output=errors //tests/ghc_cc_env:{cabal,compile,static_library}_has_xcode_env > "$RUNNER_TEMP/log" 2>&1 || rc=$?
tail -12 "$RUNNER_TEMP/log" | cut -c1-400
result "tests of the Xcode environment" "exit $rc" "exit 0"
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
