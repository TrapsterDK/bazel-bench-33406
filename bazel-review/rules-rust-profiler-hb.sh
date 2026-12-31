# A coverage build passes the profiler runtime of rustc on with a static library for MSVC.
name=rules-rust-profiler-hb
source "$(dirname "${BASH_SOURCE[0]}")/rules-rust-common.sh"
suite=//test/unit/cc_info
coverage="--collect_code_coverage --instrumentation_filter=^//coverage_link[/:]"
mkdir coverage_link
cat > coverage_link/BUILD.bazel <<'B'
load("@rules_cc//cc:defs.bzl", "cc_binary")
load("//rust:defs.bzl", "rust_static_library")

rust_static_library(
    name = "twice",
    srcs = ["twice.rs"],
    edition = "2021",
)

cc_binary(
    name = "main",
    srcs = ["main.cc"],
    deps = [":twice"],
)
B
cat > coverage_link/twice.rs <<'B'
#[no_mangle]
pub extern "C" fn twice(x: i32) -> i32 {
    x * 2
}
B
cat > coverage_link/main.cc <<'B'
extern "C" int twice(int x);
int main() { return twice(21) == 42 ? 0 : 1; }
B

apply test
must_fail "profiler runtime test without the fix" 3 'unexpected profiler runtimes in the CcInfo: \[\]' \
  test --test_output=errors "$suite:staticlib_coverage_runtime_test"
must_fail "coverage link without the fix" 1 'unresolved external symbol __llvm_profile_runtime' \
  build $coverage //coverage_link:main

apply fix
must_pass "cc_info tests with the fix" test --keep_going --test_output=errors "$suite/..."
must_pass "coverage link with the fix" build $coverage //coverage_link:main
rc=0
LLVM_PROFILE_FILE="$(cygpath -m "$RUNNER_TEMP")/twice.profraw" bazel-bin/coverage_link/main.exe || rc=$?
result "run of the instrumented binary" "exit $rc" "exit 0"
if [ -s "$RUNNER_TEMP/twice.profraw" ]; then profile=written; else profile=missing; fi
result "profile" "$profile" written
finish
