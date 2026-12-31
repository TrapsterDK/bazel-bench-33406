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

fails() { # <texts of the failure, each on its line> <bazel arguments>
  local code=0 texts=$1 text
  shift
  run "$@" > "$root/base.log" 2>&1 || code=$?
  tail -n 40 "$root/base.log"
  [ "$code" != 0 ] || { echo "ERROR: $* works without the fix"; exit 1; }
  while read -r text; do
    grep -qF "$text" "$root/base.log" || { echo "ERROR: no '$text' in the failure"; exit 1; }
  done <<< "$texts"
  rm "$root/base.log"
  echo "RESULT: $* fails without the fix"
}

# The result of each test. Those that need the Android SDK fail on both sides.
flutter_tests() {
  local code=0
  # emulator_runner_build_test downloads Google's emulator and system image.
  run test --keep_going --test_summary=short -- //flutter/tests/... -//flutter/tests:emulator_runner_build_test > "$root/$1.log" 2>&1 || code=$?
  grep -E '^//flutter/tests.* (PASSED|FAILED|NO STATUS|SKIPPED|FLAKY|TIMEOUT)' "$root/$1.log" |
    sed -E 's/ in [0-9.]+s.*//; s/\(cached\) //; s/ +/ /g' | sort > "$root/$1.txt" || true
  tail -n 5 "$root/$1.log"
  local total passed failed
  total=$(grep -c . "$root/$1.txt" || true)
  passed=$(grep -c ' PASSED' "$root/$1.txt" || true)
  failed=$(grep -c ' FAILED' "$root/$1.txt" || true)
  echo "RESULT: //flutter/tests/... $1 the fix: $passed passed, $failed failed, $((total - passed - failed)) other (exit code $code)"
  ! grep -q emulator_runner_build_test "$root/$1.txt" || { echo "ERROR: the emulator test ran"; exit 1; }
  [ "$(grep -c PASSED "$root/$1.txt")" -gt 500 ] || { grep ERROR "$root/$1.log" | head -20; echo "ERROR: too few tests ran"; exit 1; }
}

flutter_tests before
git apply "$patches/flutter-macro-labels-test.patch"
cd e2e/packages
fails "labels this module cannot see
[unknown repo 'rules_flutter' requested from
[unknown repo 'platforms' requested from" test $test

# Bazel's own error for two of the targets, with the check of the test off.
check=asset_bundle/external_repo/app_macros/visible_labels.bzl
macros=@ext_assets//app_macros
cp $check "$root/check.bzl"
python3 - $check <<'PY'
import sys
text = open(sys.argv[1]).read()
assert text.count("    if found:\n") == 1
open(sys.argv[1], "w").write(text.replace("    if found:\n", "    if False:\n"))
PY
fails "No repository visible as '@rules_flutter'" build --nobuild $macros:android_manifest
fails "No repository visible as '@platforms'" query "labels(target_compatible_with, $macros:linux_test)"
mv "$root/check.bzl" $check

cd "$root"
git apply "$patches/flutter-macro-labels-fix.patch"
cd e2e/packages
run query "labels(target_compatible_with, $macros:linux_test)" | tee "$root/labels.txt"
grep -q 'platforms.*//os:linux' "$root/labels.txt" || { echo "ERROR: no label"; exit 1; }

# The test must notice each label of the fix: undo them one at a time.
cat > "$root/undo.py" <<'PY'
import re
import subprocess
import sys

root, target, command = sys.argv[1], sys.argv[2], sys.argv[3:]
LABEL = re.compile(r'Label\(("@(?:rules_flutter|platforms)//[^()]*)\)')
diff = subprocess.run(["git", "-C", root, "diff", "-U0", "--", "flutter"], check=True, capture_output=True, text=True).stdout
places = []
for line in diff.splitlines():
    if line.startswith("+++ b/"):
        path = line[6:]
    elif line.startswith("@@"):
        number = int(re.match(r"@@ -\S+ \+(\d+)", line)[1])
    elif line.startswith("+"):
        assert len(LABEL.findall(line)) == 1, line
        places.append((path, number))
        number += 1
assert len(places) == 49, len(places)
unnoticed = []
for path, number in places:
    file = root + "/" + path
    text = open(file).read()
    lines = text.splitlines(True)
    lines[number - 1] = LABEL.sub(r"\1", lines[number - 1])
    open(file, "w").write("".join(lines))
    done = subprocess.run(command + [target], capture_output=True, text=True)
    open(file, "w").write(text)
    noticed = done.returncode != 0 and "labels this module cannot see" in done.stderr
    print("noticed" if noticed else "NOT NOTICED", f"{path}:{number}", lines[number - 1].strip(), flush=True)
    if not noticed:
        unnoticed.append(number)
        print(done.stderr[-1500:], flush=True)
if unnoticed:
    sys.exit(f"ERROR: {len(unnoticed)} of {len(places)} labels can be undone unnoticed")
print(f"RESULT: the test fails when any one of the {len(places)} labels is undone")
PY
python3 "$root/undo.py" "$root" $macros:all bazel $startup query $opts
run query $macros:all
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
