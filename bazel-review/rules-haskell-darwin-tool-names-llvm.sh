# Builds a Haskell library, binary and Cabal library on macOS with an LLVM toolchain. All must fail
# without the fix and pass with it. The targets are in a package of their own: in the root package
# GHC finds the sources of the other targets, and the Cabal wrapper changes the version number.
set -eu
bench=$(realpath ../bench/bazel-review)
git apply "$bench/rules-haskell-darwin-tool-names-base.patch"
git add -A
git apply "$bench/rules-haskell-darwin-tool-names.patch"
git diff -- haskell > "$RUNNER_TEMP/fix.patch"
git apply "$bench/rules-haskell-darwin-tool-names-bazel9.patch"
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

llvm=$RUNNER_TEMP/llvm
# The rules do not pass the SDK of the toolchain when GHC compiles the main function or to Cabal.
# Those are other faults, so the targets name an SDK themselves.
sdk=$(xcrun --sdk macosx --show-sdk-path)
[ -d "$sdk/usr/include/ffi" ] || { echo "RESULT setup: no ffi headers in the SDK $sdk, nothing was tested"; exit 1; }
sources "$llvm/pkg" \
  "\"-optc-isysroot\", \"-optc$sdk\", \"-optc-I$sdk/usr/include/ffi\"" \
  "\"--ghc-option=-optc-isysroot\", \"--ghc-option=-optc$sdk\", \"--ghc-option=-optl-isysroot\", \"--ghc-option=-optl$sdk\""
cat > "$llvm/MODULE.bazel" <<MODULE
bazel_dep(name = "rules_haskell", version = "1.0")
local_path_override(module_name = "rules_haskell", path = "$PWD")
bazel_dep(name = "llvm", version = "0.8.26")
register_toolchains("@llvm//toolchain:all")

# Dependencies of the rules that do not load with Bazel 9 in their own versions.
bazel_dep(name = "aspect_bazel_lib", version = "2.22.5")
bazel_dep(name = "rules_cc", version = "0.2.30")
bazel_dep(name = "rules_nodejs", version = "6.7.7")
bazel_dep(name = "rules_sh", version = "0.5.0")
MODULE
# The version of the report. Bazel 7 cannot load the llvm module, and Bazel 8 makes up the paths of
# ld and strip, which Cabal needs.
echo 9.3.1 > "$llvm/.bazelversion"
llvm_flags="--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60 --check_direct_dependencies=off"
# The toolchain has llvm-ar, llvm-otool and llvm-install-name-tool, but not among its files, so a
# sandbox hides them.
llvm_local="$llvm_flags --spawn_strategy=local"

cd rules_haskell_tests
(cd "$llvm" && analyzed $llvm_local //pkg:all) || setup_failed LLVM
echo "RESULT setup: all workspaces are fine"

git -C .. apply -R "$RUNNER_TEMP/fix.patch"
for target in lib bin cabal; do
  fault='-static option: must be specified'
  [ "$target" != cabal ] || fault="unknown argument '-r'"
  cd "$llvm"
  check "LLVM without the fix: $target" "$fault" $llvm_local "//pkg:$target"
  cd "$OLDPWD"
done

# The archiver fails first, so look for the other tools next to it again, but not for ar.
git -C .. apply "$RUNNER_TEMP/fix.patch"
tool='darwin_tool(archiver, name, cc_toolchain.all_files)'
grep -qF "$tool" ../haskell/cc.bzl
cp ../haskell/cc.bzl "$RUNNER_TEMP/cc.bzl"
perl -pi -e 's/\Q'"$tool"'\E/$& if name == "ar" else archiver.rpartition("\/")[0] + "\/" + name/' ../haskell/cc.bzl
git diff --no-index "$RUNNER_TEMP/cc.bzl" ../haskell/cc.bzl | grep '^[+-] ' || true
cd "$llvm"
check "LLVM with the fix only for ar: lib" 'could not execute.*/otool' $llvm_local //pkg:lib
cd "$OLDPWD"
cp "$RUNNER_TEMP/cc.bzl" ../haskell/cc.bzl

for target in lib bin cabal; do
  cd "$llvm"
  check "LLVM with the fix: $target" pass $llvm_local "//pkg:$target"
  cd "$OLDPWD"
done

(cd "$llvm" && bazel shutdown)
exit $status
