set -euo pipefail
. ../bench/bazel-review/test-then-fix.sh
root=$PWD
test=//tools/dev_tool:chrome_session_test
file=tools/dev_tool/test/chrome_session_test.dart
error="Bad state: Chrome closed its DevTools connection before showing"
drive=${GITHUB_WORKSPACE%%[\\/]*}
startup="--output_user_root=$drive/b"

# No Android SDK or NDK: their download needs an accepted licence.
unset ANDROID_HOME ANDROID_SDK_ROOT ANDROID_NDK ANDROID_NDK_HOME ANDROID_NDK_ROOT ANDROID_NDK_LATEST_HOME
python - <<'PY'
import re
for d in ("", "e2e/packages/", "e2e/apps/"):
    path = d + "MODULE.bazel"
    text, n = re.subn(
        r'^bazel_dep\(name = "hermetic_android_toolchains".*?^register_toolchains\(.*?^\)\n',
        "", open(path, encoding="utf-8", newline="").read(), flags=re.M | re.S)
    assert n == 1 and "@hermetic_android" not in text, path
    open(path, "w", encoding="utf-8", newline="").write(text)
    path = d + ".bazelrc"
    lines = open(path, encoding="utf-8", newline="").read().splitlines(True)
    kept = [l for l in lines if "ACCEPTED_ANDROID" not in l]
    assert len(kept) < len(lines), path
    open(path, "w", encoding="utf-8", newline="").write("".join(kept))
PY
opts="$opts --lockfile_mode=off"

repeat() { # <name> <runs>
  code=0
  run test --nocache_test_results --test_output=errors --runs_per_test="$2" $test > "$root/$1.log" 2>&1 || code=$?
  tail -n 40 "$root/$1.log"
  case $code in 0 | 3) ;; *) echo "ERROR: exit code $code, the test did not run"; exit 1 ;; esac
  grep -q "Stats over $2 runs" "$root/$1.log" || { echo "ERROR: not $2 runs"; exit 1; }
  errors=$(grep -cF "$error" "$root/$1.log" || true)
  echo "RESULT: $1: $2 runs, exit code $code, $errors ended with the unhandled error"
}

# One second between the drop and what follows it, so the wait fails first.
force() {
  sed -i "s/^      await browser.dropBrowserConnections();/&\n      await Future<void>.delayed(const Duration(seconds: 1));/" $file
  [ "$(grep -c 'Duration(seconds: 1))' $file)" = 1 ] || { echo "ERROR: nothing forced"; exit 1; }
}

cp $file "$root/original.dart"
repeat old 200
[ "$code" = 0 ] || [ "$errors" -gt 0 ] || { echo "ERROR: the old test failed for another reason"; exit 1; }
force
repeat old-forced 20
[ "$code" = 3 ] && [ "$errors" -ge 20 ] || { echo "ERROR: not every forced run failed with the error"; exit 1; }
mv "$root/original.dart" $file

git apply "$patches/flutter-cdp-drop-race-fix.patch"
run test --nocache_test_results --test_output=all $test 2>&1 | tee "$root/once.log"
grep -q '+26: All tests passed' "$root/once.log" || { echo "ERROR: not all 26 tests ran"; exit 1; }
repeat new 200
[ "$code" = 0 ] || { echo "ERROR: the new test failed"; exit 1; }
run test --nocache_test_results --test_output=errors //tools/dev_tool/... 2>&1 | tee "$root/package.log"
grep -qE '^//tools/dev_tool:chrome_session_test .*PASSED' "$root/package.log" || { echo "ERROR: the test did not run in the package"; exit 1; }
echo "RESULT: //tools/dev_tool/... passes: $(grep -cE '^//tools/dev_tool.* PASSED' "$root/package.log") passed, $(grep -cE '^//tools/dev_tool.* SKIPPED' "$root/package.log" || true) skipped"
force
repeat new-forced 20
[ "$code" = 0 ] || { echo "ERROR: the new test failed with the order forced"; exit 1; }
echo "RESULT: the new test passes every run, also with the order forced"
