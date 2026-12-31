# Runs the upstream tests that cover the change.
source "$(dirname "${BASH_SOURCE[0]}")/rules-rust-cfg-env-common.sh"

apply live
apply test
apply fix
must_pass "covering tests with the fix" test --keep_going --test_output=errors \
  //test/cargo_build_script/... //cargo/private/... //cargo/tests/... //test/unit/... \
  //test/extra_exec_rustc_flags:lib_build
ran "$package:target_cfg_test"
ran '//test/cargo_build_script[/:][^ ]*'
ran '//cargo/private[/:][^ ]*'
ran '//cargo/tests[/:][^ ]*'
ran '//test/unit[/:][^ ]*'
ran '//test/extra_exec_rustc_flags:lib_build'

if [ "$name" = rules-rust-cfg-env-hb ]; then
  gate=//test/pipelining_bootstrap_gate:unstable
  must_fail "bootstrap gate" E0725 build --//rust/settings:pipelined_compilation "$gate"
  must_pass "bootstrap gate with its own allow list" build --//rust/settings:pipelined_compilation \
    --//rust/settings:extra_rustc_env=RUSTC_BOOTSTRAP=1 \
    --//rust/settings:extra_rustc_flag=-Zallow-features=trait_alias "$gate"
fi

finish
