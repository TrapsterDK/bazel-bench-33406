set -euo pipefail
. ../bench/bazel-review/test-then-fix.sh
root=$PWD
test=//asset_bundle/tests:macros_in_another_module_test

# No Android SDK or NDK: their download needs an accepted licence. Without
# ANDROID_HOME, rules_android gives an empty @androidsdk.
unset ANDROID_HOME ANDROID_SDK_ROOT ANDROID_NDK ANDROID_NDK_HOME ANDROID_NDK_ROOT ANDROID_NDK_LATEST_HOME
python3 - <<'PY'
import re
for d in ("", "e2e/packages/", "e2e/apps/"):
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

fails() { # <text of the failure> <command> <target>
  local code=0
  run "$2" "$3" > "$root/base.log" 2>&1 || code=$?
  tail -n 40 "$root/base.log"
  [ "$code" != 0 ] || { echo "ERROR: $3 works without the fix"; exit 1; }
  grep -q "$1" "$root/base.log" || { echo "ERROR: failed for another reason"; exit 1; }
  rm "$root/base.log"
  echo "RESULT: $2 $3 fails without the fix"
}

# The result of each test. Those that need the Android SDK fail on both sides.
flutter_tests() {
  local code=0
  run test --keep_going --test_summary=short //flutter/tests/... > "$root/$1.log" 2>&1 || code=$?
  grep -E '^//flutter/tests.* (PASSED|FAILED|NO STATUS|SKIPPED|FLAKY|TIMEOUT)' "$root/$1.log" |
    sed -E 's/ in [0-9.]+s.*//; s/\(cached\) //; s/ +/ /g' | sort > "$root/$1.txt" || true
  tail -n 5 "$root/$1.log"
  echo "exit code $code, $(grep -c PASSED "$root/$1.txt") passed"
  [ "$(grep -c PASSED "$root/$1.txt")" -gt 500 ] || { grep ERROR "$root/$1.log" | head -20; echo "ERROR: too few tests ran"; exit 1; }
}

flutter_tests before
git apply "$patches/flutter-macro-labels-test.patch"
cd e2e/packages
fails "No repository visible as '@rules_flutter'" query @ext_assets//:all
fails "No repository visible as '@platforms'" query @ext_assets//app_macros:all
fails "No repository visible as" test $test
cd "$root"
git apply "$patches/flutter-macro-labels-fix.patch"
cd e2e/packages
run query @ext_assets//app_macros:all
run test --test_output=errors $test
echo "RESULT: $test passes with the fix"
run test --test_output=errors //asset_bundle/tests/...
echo "RESULT: the asset_bundle tests pass with the fix"

cd "$root"
flutter_tests after
diff before.txt after.txt || { echo "ERROR: the results of //flutter/tests/... differ"; exit 1; }
echo "RESULT: //flutter/tests/... gives the same results with the fix"

cd e2e/apps
if [ "$RUNNER_OS" = macOS ]; then
  run build //macos_example:macos_example_paid
  echo "RESULT: the macOS app builds with the fix"
  run test --test_output=errors //ios_example:ios_app_build_test
  echo "RESULT: the iOS app builds for the simulator with the fix"
else
  sudo apt-get update -qq
  sudo apt-get install -y -qq libgtk-3-dev > /dev/null
  run build //desktop_example:linux_app
  echo "RESULT: the Linux app builds with the fix"
fi
