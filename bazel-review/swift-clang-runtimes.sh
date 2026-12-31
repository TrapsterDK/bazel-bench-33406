# A file of the standalone toolchain is private to its package on Bazel 10, unless it is exported.
source ../bench/bazel-review/batch20/swift.sh
fix=swift-clang-runtimes
flag=--incompatible_no_implicit_file_export
if [[ $RUNNER_OS == macOS ]]; then
  if [[ -d /Applications/Xcode_26.2.app ]]; then
    export DEVELOPER_DIR=/Applications/Xcode_26.2.app/Contents/Developer
  fi
  xcodebuild -version
  runtime=@swift_toolchain_xcode//:usr/lib/clang/21/lib/darwin/libclang_rt.fuzzer_osx.a
else
  runtime=@swift_toolchain_ubuntu22.04//:usr/lib/clang/21/lib/linux/libclang_rt.fuzzer-x86_64.a
fi

probe() {
  mkdir probe
  cat >probe/BUILD <<EOF
load("@rules_cc//cc:cc_binary.bzl", "cc_binary")

filegroup(
    name = "runtime",
    srcs = ["$runtime"],
)

cc_binary(
    name = "fuzz",
    srcs = ["fuzz.cc"],
    additional_linker_inputs = ["$runtime"],
    copts = ["-fsanitize=fuzzer-no-link"],
    linkopts = ["\$(execpath $runtime)"],
    tags = ["manual"],
)

cc_binary(
    name = "fuzz_of_xcode",
    srcs = ["fuzz.cc"],
    copts = ["-fsanitize=fuzzer-no-link"],
    linkopts = ["-fsanitize=fuzzer"],
    tags = ["manual"],
)
EOF
  cat >probe/fuzz.cc <<'EOF'
#include <cstddef>
#include <cstdint>

extern "C" int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
  volatile int sum = 0;
  for (size_t i = 0; i < size; i++) sum = sum + data[i];
  return 0;
}
EOF
}

has_tests() {
  grep -qE 'out of [1-9][0-9]* tests?: .*pass' "$log" || { cat "$log"; echo "WRONG: no test ran"; exit 1; }
}

result() { echo "RESULT $RUNNER_OS: $*"; }

use $fix.test
probe
must_pass b build //probe:runtime
result "without the fix, the default of $(bazel --version): the label can be used"
must_fail 'not visible from' b build $flag //probe:runtime
result "without the fix, $flag: not visible"
if [[ $RUNNER_OS == macOS ]]; then
  must_fail 'not visible from' b test $flag //test/standalone_toolchain:all
  result "without the fix, $flag: the new test fails"
fi

# Rolling is not pinned, so other failures only get reported.
if USE_BAZEL_VERSION=rolling b build //probe:runtime >"$log" 2>&1; then
  result "without the fix, rolling Bazel: the label can be used"
elif grep -m 2 'not visible from' "$log"; then
  result "without the fix, rolling Bazel without a flag: not visible"
else
  tail -n 30 "$log"
  result "rolling Bazel: another failure, see above"
fi
USE_BAZEL_VERSION=rolling bazel --version || true

use $fix.test $fix
probe
must_pass b build $flag //probe:runtime
result "with the fix, $flag: visible"
must_pass b test $flag //test/standalone_toolchain:all
has_tests
must_pass b test //test/standalone_toolchain:all
has_tests
result "with the fix, the new test passes with and without $flag"

if [[ $RUNNER_OS == macOS ]]; then
  must_fail 'libclang_rt\.fuzzer_osx\.a' b build //probe:fuzz_of_xcode
  result "Xcode has no libFuzzer"
  must_pass b run $flag //probe:fuzz -- -runs=1000
  grep -E 'Done 1000 runs' "$log" || { cat "$log"; echo "WRONG: the fuzzer did not run"; exit 1; }
  result "with the fix, a fuzz target linked with the exported runtime runs"
fi
must_pass b build //examples/embedded:ApplicationBinary
result "with the fix, //examples/embedded:ApplicationBinary builds"
no_android_repositories
