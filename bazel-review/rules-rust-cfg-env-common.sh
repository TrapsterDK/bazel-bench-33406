# Body of rules-rust-cfg-env-{bb,hb}.sh. `name` selects the patches, which apply in the order
# live (the head that the PR has now), test, fix. `before` is the new test without our commit.
set -eu
export USE_BAZEL_VERSION=9.1.0
patches="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
flags="--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
log="$RUNNER_TEMP/log"
status=0
result() { echo "RESULT $1: $2"; [ "$2" = "$3" ] || status=1; }
apply() { git apply "$patches/$name-$1.patch"; }

run() {
  local command="$1"
  shift
  if [ "$command" = test ]; then set -- --nocache_test_results "$@"; fi
  rc=0
  bazel --nohome_rc "$command" $flags "$@" > "$log" 2>&1 || rc=$?
  tail -40 "$log" | cut -c1-1500
}

# must_fail NAME MESSAGE_REGEX BAZEL_ARGS...
must_fail() {
  local what="$1" message="$2"
  shift 2
  run "$@"
  if [ "$rc" = 1 ] && grep -q -- "$message" "$log"; then
    result "$what" "fails as expected" "fails as expected"
  else
    result "$what" "exit $rc, expected 1 and '$message'" "fails as expected"
  fi
}

must_pass() {
  local what="$1"
  shift
  run "$@"
  [ "$rc" = 0 ] || grep -E '^(ERROR|FAIL)|FAILED' "$log" | head -40 | cut -c1-1500 || true
  result "$what" "exit $rc" "exit 0"
}

# ran LABEL_REGEX: the last command ran and passed at least one such test.
ran() {
  local count
  count="$(grep -cE "^$1 +PASSED in " "$log" || true)"
  echo "$count tests passed for $1"
  if [ "$count" -gt 0 ]; then
    result "tests ran for $1" "yes" "yes"
  else
    result "tests ran for $1" "none" "yes"
  fi
}

package=//test/cargo_build_script/target_cfg
bootstrap="--//rust/settings:extra_rustc_env=RUSTC_BOOTSTRAP=1 --//rust/settings:extra_rustc_flags=-Zshare-generics=y"
rejected='the option .Z. is only accepted on the nightly compiler'

apply before
# Line 11 of build.rs is the first check of a feature from the settings.
must_fail "new target cfg test without our commit" 'panicked at .*build\.rs:11:' test "$package:target_cfg_test"
git apply -R "$patches/$name-before.patch"

apply live
must_pass "target cfg test of the live head" test "$package:target_cfg_test"
ran "$package:target_cfg_test"
must_pass "crate with the settings, live head" build $bootstrap "$package:options_library"
must_fail "build script with the settings, live head" "$rejected" build $bootstrap "$package:options_build_script"

apply test
must_fail "new target cfg test, live head" "$rejected" test "$package:target_cfg_test"

apply fix
must_pass "new target cfg test with the fix" test "$package:target_cfg_test"
ran "$package:target_cfg_test"
must_pass "crate and build script with the settings and the fix" build $bootstrap \
  "$package:options_library" "$package:options_build_script"

# With the variables in the environment of the action, build.rs sees them and must fail.
rule=cargo/private/cargo_build_script.bzl
cp "$rule" "$RUNNER_TEMP/rule.bzl"
sed -i 's/^    env\.update(toolchain\.env)$/&\n    env.update(collect_configuration_rustc_env(ctx))/' "$rule"
must_fail "target cfg test with the variables in the action environment" \
  'RUSTC_BOOTSTRAP").is_none()' test "$package:target_cfg_test"
cp "$RUNNER_TEMP/rule.bzl" "$rule"

must_pass "covering tests with the fix" test --keep_going --test_output=errors \
  //test/cargo_build_script/... //cargo/private/... //test/unit/...
ran "$package:target_cfg_test"
ran '//test/cargo_build_script[/:][^ ]*'
ran '//cargo/private[/:][^ ]*'
ran '//test/unit[/:][^ ]*'

bazel --nohome_rc shutdown
[ "$status" = 0 ] && echo "RESULT ALL OK"
exit "$status"
