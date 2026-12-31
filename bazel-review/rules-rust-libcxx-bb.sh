# Build scripts get CXXSTDLIB=c++ from a C++ toolchain with a static libc++.
name=rules-rust-libcxx-bb
source "$(dirname "${BASH_SOURCE[0]}")/rules-rust-common.sh"
source "$bench/rules-rust-libcxx-project.sh"
suite=//test/unit/cc_toolchain_runtime_lib
rules="$PWD"
project="$RUNNER_TEMP/project"
write_project "$project" "$rules"

apply test
must_fail "libcxx test without the fix" 3 'Expected "c++", but got ""' \
  test --test_output=errors "$suite:runtime_libs_test/build_script_libcxx"
cd "$project"
must_fail "cc 1.6.0 without the fix" 1 'unable to find library -lstdc++' build --verbose_failures //:main_old_cc
must_pass "cc 1.16.0 without the fix" run //:main_new_cc
cd "$rules"

apply fix
must_pass "runtime library and build script tests with the fix" test --keep_going --test_output=errors \
  "$suite/..." //test/cargo_build_script/...
cd "$project"
must_pass "cc 1.6.0 with the fix" run //:main_old_cc
must_pass "cc 1.16.0 with the fix" run //:main_new_cc
bazel $startup shutdown
cd "$rules"
finish
