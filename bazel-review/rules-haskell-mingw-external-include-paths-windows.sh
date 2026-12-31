# Requests external_include_paths for a cc_library that includes a header of another repository.
# GHC's MinGW compiler must get -isystem for it only with the fix, and compile the library.
set -eu
git apply "$(cygpath -m "$(realpath ../bench/bazel-review/rules-haskell-mingw-external-include-paths.patch)")"
temp=$(cygpath -m "$RUNNER_TEMP")
git diff -- haskell > "$temp/fix.patch"
flags="--config=windows-bindist --enable_bzlmod --noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
startup="--output_user_root=C:/_bzl"
status=0
result() { echo "RESULT $1: $2"; [ "$2" = "$3" ] || status=1; }

mkdir -p rules_haskell_tests/tests/external_header
cat > rules_haskell_tests/tests/external_header/BUILD.bazel <<'BUILD'
load("@rules_cc//cc:defs.bzl", "cc_library")

cc_library(
    name = "lib",
    srcs = ["lib.cc"],
    deps = ["@bazel_tools//tools/cpp/runfiles"],
)
BUILD
cat > rules_haskell_tests/tests/external_header/lib.cc <<'CC'
#include "tools/cpp/runfiles/runfiles.h"
int answer() { return 42; }
CC

# Prints how the compile action gets the directory of the other repository.
include_flag() {
  bazel $startup aquery $flags "$@" 'mnemonic("CppCompile", //tests/external_header:lib)' > "$temp/aquery" 2> "$temp/log" || { tail -20 "$temp/log" >&2; echo "aquery failed"; return; }
  tr -d "'\\\\\r\n" < "$temp/aquery" | tr -s ' ' > "$temp/line"
  grep -o 'exec [^ ]*\|[^ ]*mingw[^ ]*' "$temp/line" | head -2 >&2 || true
  if grep -q -- '-isystem external/bazel_tools ' "$temp/line"; then
    echo "-isystem"
  elif grep -q -- '-iquote external/bazel_tools ' "$temp/line"; then
    echo "-iquote"
  else
    grep -o -- '-i[a-z]* [^ ]*' "$temp/line" >&2 || true
    echo "neither"
  fi
}
feature=--features=external_include_paths

git apply -R "$temp/fix.patch"
cd rules_haskell_tests
result "requested without the fix" "$(include_flag $feature)" "-iquote"
rc=0
bazel $startup test $flags --test_output=errors //tests/mingw-cc-toolchain/... || rc=$?
result "test without the fix" "exit $rc" "exit 3"

git -C .. apply "$temp/fix.patch"
result "requested with the fix" "$(include_flag $feature)" "-isystem"
result "not requested with the fix" "$(include_flag)" "-iquote"
for target in "build $feature //tests/external_header:lib" "test --test_output=errors //tests/mingw-cc-toolchain/..."; do
  rc=0
  bazel $startup ${target%% *} $flags ${target#* } || rc=$?
  result "$target with the fix" "exit $rc" "exit 0"
done
bazel $startup shutdown
exit $status
