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
must_fail "link without the fix" 1 'unable to find library -lstdc++' build --verbose_failures //:main
cd "$rules"

apply fix
must_pass "runtime library and build script tests with the fix" test --keep_going --test_output=errors \
  "$suite/..." //test/cargo_build_script/...
cd "$project"
must_pass "link and run with the fix" run //:main
bazel $startup shutdown
cd "$rules"
finish
