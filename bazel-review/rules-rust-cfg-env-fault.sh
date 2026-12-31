# Shows the fault without the change and the pass with it.
source "$(dirname "${BASH_SOURCE[0]}")/rules-rust-cfg-env-common.sh"

if [ "$name" = rules-rust-cfg-env-hb ]; then
  must_pass "pipelined crate and build script with a -Z flag, base" build $pipelined \
    "$package:options_library" "$package:options_build_script"
fi

apply before
# Line 11 of build.rs is the first check of a feature from the settings.
must_fail "new target cfg test without our commit" 'panicked at .*build\.rs:11:' test "$package:target_cfg_test"
git apply -R "$patches/$name-before.patch"

apply live
must_pass "target cfg test of the live head" test "$package:target_cfg_test"
ran "$package:target_cfg_test"
must_pass "crate with the settings, live head" build $bootstrap "$package:options_library"
must_fail "build script with the settings, live head" "$rejected" build $bootstrap "$package:options_build_script"
if [ "$name" = rules-rust-cfg-env-hb ]; then
  must_pass "pipelined crate with a -Z flag, live head" build $pipelined "$package:options_library"
  must_fail "pipelined build script with a -Z flag, live head" "$rejected" build $pipelined \
    "$package:options_build_script"
fi

apply test
must_fail "new target cfg test, live head" "$rejected" test "$package:target_cfg_test"
if [ "$name" = rules-rust-cfg-env-hb ]; then
  must_fail "pipelined compilation test, live head" "$rejected" test "$package:pipelined_compilation_test"
fi

apply fix
must_pass "new target cfg test with the fix" test "$package:target_cfg_test"
ran "$package:target_cfg_test"
must_pass "crate and build script with the settings and the fix" build $bootstrap \
  "$package:options_library" "$package:options_build_script"
if [ "$name" = rules-rust-cfg-env-hb ]; then
  must_pass "pipelined compilation test with the fix" test "$package:pipelined_compilation_test"
  ran "$package:pipelined_compilation_test"
  must_pass "pipelined crate and build script with a -Z flag and the fix" build $pipelined \
    "$package:options_library" "$package:options_build_script"
fi

# With the variable in the environment of the action, build.rs sees it and must fail.
rule=cargo/private/cargo_build_script.bzl
cp "$rule" "$RUNNER_TEMP/rule.bzl"
sed -i 's/^    env\.update(toolchain\.env)$/&\n    env["RUSTC_BOOTSTRAP"] = "1"/' "$rule"
grep -q '^    env\["RUSTC_BOOTSTRAP"\] = "1"$' "$rule"
must_fail "target cfg test with the variable in the action environment" \
  'RUSTC_BOOTSTRAP").is_none()' test "$package:target_cfg_test"
cp "$RUNNER_TEMP/rule.bzl" "$rule"

finish
