# Runs hsc2hs with a C compiler for another CPU. The GHC bindist only claims to target that CPU:
# this shows how hsc2hs runs, it is not a build with a real cross compiler.
set -eu
git apply "$(realpath ../bench/bazel-review/rules-haskell-hsc2hs-cross-compile.patch)"
git diff -- haskell > "$RUNNER_TEMP/fix.patch"
flags="--config=linux-bindist --enable_bzlmod --noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
status=0
result() { echo "RESULT $1: $2"; [ "$2" = "$3" ] || status=1; }

command -v aarch64-linux-gnu-gcc || { sudo apt-get update -q | tail -1; sudo apt-get install -yq gcc-aarch64-linux-gnu | tail -1; }
package=rules_haskell_tests/tests/hsc_cross
mkdir -p "$package"
cat > "$package/BUILD.bazel" <<'BUILD'
load("@rules_haskell//haskell:defs.bzl", "haskell_library")

haskell_library(
    name = "lib",
    testonly = True,
    srcs = ["Lib.hsc"],
    deps = ["//tests/hackage:base"],
)
BUILD
cat > "$package/Lib.hsc" <<'HS'
module Lib where

#ifdef __aarch64__
#define CPU 64
#else
#define CPU 86
#endif

cpu, longSize :: Int
cpu = #{const CPU}
longSize = #{size long}
HS

git apply -R "$RUNNER_TEMP/fix.patch"
cd rules_haskell_tests
rc=0
bazel build $flags //tests/hsc_cross:lib || rc=$?
result "native build without the fix" "exit $rc" "exit 0"
ghc=$(bazel info $flags output_base 2>/dev/null)/external/rules_haskell~~haskell_toolchains~rules_haskell_ghc_linux_amd64
settings=$(readlink -f "$ghc/lib/lib/settings" || true)
[ -f "$settings" ] || settings=$(find "$ghc/lib" -name settings | head -1)
cp "$settings" "$RUNNER_TEMP/settings"

# Prints what hsc2hs wrote. GHC can't compile the library, so the build itself always fails.
cross() {
  chmod u+w "$settings"
  sed -i 's/("target platform string", "[^"]*")/("target platform string", "aarch64-unknown-linux")/' "$settings"
  bazel build $flags --repo_env=CC=/usr/bin/aarch64-linux-gnu-gcc //tests/hsc_cross:lib > "$RUNNER_TEMP/log" 2>&1 || true
  cp "$RUNNER_TEMP/settings" "$settings"
  "$ghc/bin/ghc" --print-target-platform >&2
  grep -E 'HaskellHsc2hs|HaskellBuildLibrary|Exec format|cross' "$RUNNER_TEMP/log" | cut -c1-400 >&2 || true
  if grep -q 'Exec format error' "$RUNNER_TEMP/log"; then
    echo "Exec format error"
  elif grep -q 'HaskellHsc2hs .*failed' "$RUNNER_TEMP/log"; then
    tail -30 "$RUNNER_TEMP/log" >&2
    echo "another failure"
  else
    find -L bazel-bin/tests/hsc_cross -name Lib.hs -exec grep -E '^(cpu|longSize) =' {} + | sed 's/.*://' | tr '\n' ' '
  fi
}

result "cross build without the fix" "$(cross)" "Exec format error"
git -C .. apply "$RUNNER_TEMP/fix.patch"
result "cross build with the fix" "$(cross)" "cpu = 64 longSize = (8) "
rc=0
bazel test $flags --test_output=errors //tests/hsc/... //tests/hsc_cross:lib || rc=$?
result "native tests with the fix" "exit $rc" "exit 0"
rm -r tests/hsc_cross

rc=0
bazel test $flags --keep_going --test_output=errors //... > "$RUNNER_TEMP/log" 2>&1 || rc=$?
grep -E '^(ERROR|FAIL|FAILED|TIMEOUT)|(FAILED|TIMEOUT|NO STATUS) ' "$RUNNER_TEMP/log" | sort -u | cut -c1-400 | head -80 || true
tail -30 "$RUNNER_TEMP/log" | cut -c1-400
result "all tests with the fix" "exit $rc" "exit 0"
if [ "$rc" != 0 ]; then
  # Shows which of the failures the base has too.
  git -C .. apply -R "$RUNNER_TEMP/fix.patch"
  bazel test $flags --keep_going //... > "$RUNNER_TEMP/base.log" 2>&1 || true
  grep -E '^(ERROR|FAIL|FAILED|TIMEOUT)|(FAILED|TIMEOUT|NO STATUS) ' "$RUNNER_TEMP/base.log" | sort -u | cut -c1-400 | sed 's/^/base: /' | head -80 || true
fi
bazel shutdown
exit $status
