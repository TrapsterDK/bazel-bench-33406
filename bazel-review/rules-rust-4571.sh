# rules_rust with rules_cc 0.2.28 and apple_support 2.9.1 links via cc_common.link.
name=rules-rust-4571
source "$(dirname "${BASH_SOURCE[0]}")/rules-rust-common.sh"
export USE_BAZEL_VERSION=9.3.3
rules="$PWD"

cd test/integration/cc_common_link
must_pass "cc_common_link tests on main" test --test_output=errors //...
cd "$rules"

apply pr
cd test/integration/cc_common_link
if [ "$RUNNER_OS" = macOS ]; then
  must_fail "cc_common_link tests with the rules_cc bump alone" 1 \
    "Expected action_config for 'c++-link-nodeps-dynamic-library' to be configured" \
    test --test_output=errors //...
else
  must_pass "cc_common_link tests with the rules_cc bump alone" test --test_output=errors //...
fi
cd "$rules"

apply fix
cd test/integration/cc_common_link
must_pass "cc_common_link tests with the fix" test --test_output=errors //...
cd ../cc_common_link_with_global_alloc
must_pass "global allocator tests with the fix" test --test_output=errors //...
cd "$rules"
must_pass "unit tests with the fix" test --keep_going --test_output=errors \
  -- //test/unit/... -//test/unit/remap_path_prefix:integration_test
must_pass "unit tests with the fix and path mapping" test --keep_going --test_output=errors \
  --experimental_output_paths=strip \
  -- //test/unit/... -//test/unit/remap_path_prefix:integration_test
finish
