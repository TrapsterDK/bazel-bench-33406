# The runner libraries of flutter_ios_app and flutter_macos_app are skipped off Apple platforms.
set -euo pipefail
. ../bench/bazel-review/test-then-fix.sh
root=$PWD

# No Android SDK or NDK: their download needs an accepted licence. Without
# ANDROID_HOME, rules_android gives an empty @androidsdk.
unset ANDROID_HOME ANDROID_SDK_ROOT ANDROID_NDK ANDROID_NDK_HOME ANDROID_NDK_ROOT ANDROID_NDK_LATEST_HOME
python3 - <<'PY'
import re
for d in ("", "e2e/packages/", "e2e/apps/", "e2e/custom_engine/"):
    path = d + "MODULE.bazel"
    text, n = re.subn(
        r'^bazel_dep\(name = "hermetic_android_toolchains".*?^register_toolchains\(.*?^\)\n',
        "", open(path).read(), flags=re.M | re.S)
    assert n == 1 and "@hermetic_android" not in text, path
    open(path, "w").write(text)
    path = d + ".bazelrc"
    lines = open(path).read().splitlines(True)
    kept = [l for l in lines if "ACCEPTED_ANDROID" not in l]
    assert len(kept) < len(lines), path
    open(path, "w").write("".join(kept))
PY
# The lock files still name what was removed.
opts="$opts --lockfile_mode=off"
# If something asks for an Android package after all, its download fails.
echo 'rewrite (dl\.google\.com/android/.*) blocked.invalid/$1' > "$root/downloader.cfg"
opts="$opts --downloader_config=$root/downloader.cfg"

# rules_swift makes a Linux toolchain from the swiftc of the runner image. Without it, a build
# fails as on a machine with no Swift.
if [ "$RUNNER_OS" = Linux ]; then
  while swiftc=$(command -v swiftc); do sudo rm -f "$swiftc"; hash -r; done
fi

git apply "$patches/rules-flutter-runner-compat-test.patch"
runners="//macos_example:__app_runner //ios_example:__app_runner"
tests="//macos_example:macos_app_runner_skipped_on_linux_test //ios_example:ios_app_runner_skipped_on_linux_test"

# attempt <bazel command and arguments>: exit code in $code, log in $root/run.log
attempt() {
  code=0
  (cd "$root/e2e/apps" && run "$@") > "$root/run.log" 2>&1 || code=$?
  tail -n 40 "$root/run.log"
}

# no_swift <runner> <no-match|not-declared> <bazel command and arguments>: fails because the runner
# has no Swift toolchain. The tests build for linux_arm64, which no toolchain matches. For the
# x86_64 host, rules_swift registers a toolchain that it does not declare without a swiftc.
no_swift() {
  local runner=$1 error=$2
  shift 2
  attempt "$@"
  [ "$code" != 0 ] || { echo "ERROR: works without the fix: $*"; exit 1; }
  if [ "$error" = no-match ]; then
    grep -q "While resolving toolchains for target $runner" "$root/run.log" &&
      grep -A 3 "No matching toolchains found for types:" "$root/run.log" | grep -q "rules_swift+//toolchains:toolchain_type"
  else
    grep -q "Target '$runner' depends on toolchain '[^']*rules_swift_local_config//:linux-toolchain', which cannot be found" "$root/run.log"
  fi || { echo "ERROR: failed for another reason"; exit 1; }
}

for app in macos ios; do
  runner=//${app}_example:__app_runner
  test=//${app}_example:${app}_app_runner_skipped_on_linux_test
  no_swift $runner no-match test --skip_incompatible_explicit_targets --test_output=errors $test
  echo "RESULT base: $test fails"
  if [ "$RUNNER_OS" = Linux ]; then
    no_swift $runner not-declared build --skip_incompatible_explicit_targets $runner
    echo "RESULT base: $runner fails on Linux"
  fi
done

git apply "$patches/rules-flutter-runner-compat-fix.patch"
attempt test --skip_incompatible_explicit_targets --test_output=errors $tests
[ "$code" = 0 ] || { echo "ERROR: exit code $code with the fix"; exit 1; }
[ "$(grep -c '_runner_skipped_on_linux_test .*SKIPPED' "$root/run.log")" = 2 ] || { echo "ERROR: the two tests are not skipped"; exit 1; }
echo "RESULT fix: both runner tests are skipped"

if [ "$RUNNER_OS" = Linux ]; then
  for runner in $runners; do
    attempt build --skip_incompatible_explicit_targets $runner
    [ "$code" = 0 ] || { echo "ERROR: $runner fails with the fix"; exit 1; }
    grep -q "Target $runner was skipped" "$root/run.log" || { echo "ERROR: $runner was not skipped"; exit 1; }
    echo "RESULT fix: $runner is skipped on Linux"
  done
  exit 0
fi

attempt test --skip_incompatible_explicit_targets --test_output=errors \
  //macos_example:macos_app_control_test //macos_example:macos_app_skipped_on_linux_test \
  //macos_example:macos_app_program_test //macos_example:macos_app_one_application_configuration_test \
  //ios_example:ios_app_macos_only_control_test //ios_example:ios_app_macos_only_skipped_on_linux_test \
  //ios_example:ios_only_app_program_test //:macos_bundle_build_test //:ios_bundle_build_test
[ "$code" = 0 ] || { echo "ERROR: covering tests fail"; exit 1; }
[ "$(grep -c '_test .*PASSED' "$root/run.log")" = 7 ] || { echo "ERROR: not the seven tests that must run"; exit 1; }
echo "RESULT covering tests and both app bundles passed"
