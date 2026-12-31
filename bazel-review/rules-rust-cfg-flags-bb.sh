# CARGO_CFG_TARGET_FEATURE has the features of the extra_rustc_flag(s) settings.
name=rules-rust-cfg-flags-bb
source "$(dirname "${BASH_SOURCE[0]}")/rules-rust-common.sh"
package=//test/cargo_build_script/target_cfg

apply before
must_pass "tests of the first commit" test --test_output=errors "$package/..."
apply test
# Line 11 of build.rs is the first check of a feature from the settings.
must_fail "target cfg test without the fix" 1 'panicked at .*build\.rs:11:' \
  test --test_output=errors "$package:target_cfg_test"

apply fix
must_pass "build script tests with the fix" test --keep_going --test_output=errors \
  //test/cargo_build_script/... //cargo/private/... //test/unit/...
finish
