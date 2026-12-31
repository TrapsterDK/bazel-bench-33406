# The runner libraries of flutter_ios_app and flutter_macos_app are skipped off Apple platforms.
set -eu
. ../bench/bazel-review/test-then-fix.sh
root=$PWD
git apply "$patches/rules-flutter-runner-compat-test.patch"
runners="//macos_example:__app_runner //ios_example:__app_runner"
tests="//macos_example:macos_app_runner_skipped_on_linux_test //ios_example:ios_app_runner_skipped_on_linux_test"
# attempt <bazel command and arguments>: exit code in $code, log in $root/run.log
attempt() {
  code=0
  (cd "$root/e2e/apps" && run "$@") > "$root/run.log" 2>&1 || code=$?
  tail -n 40 "$root/run.log"
}
if [ "$RUNNER_OS" = Linux ]; then
  for target in $runners; do
    attempt build --nobuild --skip_incompatible_explicit_targets $target
    [ "$code" != 0 ] || { echo "ERROR: $target passes without the fix"; exit 1; }
    grep -Eiq "toolchain|swift|xcode" run.log || { echo "ERROR: failed for another reason"; exit 1; }
    echo "RESULT base: $target fails on Linux"
  done
  git apply "$patches/rules-flutter-runner-compat-fix.patch"
  for target in $runners; do
    attempt build --nobuild --skip_incompatible_explicit_targets $target
    [ "$code" = 0 ] || { echo "ERROR: $target fails with the fix"; exit 1; }
    grep -qi "skipped" run.log || { echo "ERROR: $target was not skipped"; exit 1; }
    echo "RESULT fix: $target is skipped on Linux"
  done
  exit 0
fi
for test in $tests; do
  attempt test --test_output=errors $test
  [ "$code" != 0 ] || { echo "ERROR: $test passes without the fix"; exit 1; }
  grep -Eq "was analysed, so Bazel found it compatible|No matching toolchains|toolchain" run.log || { echo "ERROR: failed for another reason"; exit 1; }
  echo "RESULT base: $test fails"
done
git apply "$patches/rules-flutter-runner-compat-fix.patch"
attempt test --test_output=errors $tests
[ "$code" = 0 ] && [ "$(grep -c '_runner_skipped_on_linux_test .*SKIPPED' run.log)" = 2 ] || { echo "ERROR: the two tests are not skipped"; exit 1; }
echo "RESULT fix: both runner tests are skipped"
attempt test --test_output=errors //macos_example:macos_app_control_test //macos_example:macos_app_skipped_on_linux_test \
  //macos_example:macos_app_program_test //macos_example:macos_app_one_application_configuration_test \
  //ios_example:ios_app_macos_only_control_test //ios_example:ios_app_macos_only_skipped_on_linux_test \
  //ios_example:ios_only_app_program_test //:macos_bundle_build_test //:ios_bundle_build_test
[ "$code" = 0 ] || { echo "ERROR: covering tests fail"; exit 1; }
[ "$(grep -c '_test .*PASSED' run.log)" = 7 ] || { echo "ERROR: not the seven tests that must run"; exit 1; }
echo "RESULT covering tests and both app bundles passed"
