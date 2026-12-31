# `bazel build --nobuild --keep_going //...` in e2e/packages, as the "Lock
# files" job runs it: the base, the change without REPO.bazel (5adf1e9f, Linux
# only) and the change.
set -euo pipefail
. ../bench/bazel-review/test-then-fix.sh
root=$PWD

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

# Without the Android SDK and NDK some targets may not analyse, on the base
# either, so the targets that fail are compared with the base's.
analyse() { # <name>
  code=0
  run build --nobuild --keep_going //... > "$root/$1.log" 2>&1 || code=$?
  grep -oE "(errors encountered while analyzing target|Analysis of target) '[^']+'" "$root/$1.log" |
    grep -oE "'[^']+'" | sort -u > "$root/$1.txt" || true
  count=$(grep -oE 'Analyzed [0-9]+ targets' "$root/$1.log" | grep -oE '[0-9]+' | tail -n 1 || true)
  grep -E 'ERROR|INFO: (Analyzed|Found)' "$root/$1.log" | cut -c1-500 | tail -n 30 || true
  echo "RESULT: $1: exit code $code, ${count:-0} targets analysed, $(wc -l < "$root/$1.txt") of them failed"
  [ "${count:-0}" -gt 300 ] || { tail -n 40 "$root/$1.log"; echo "ERROR: too few targets"; exit 1; }
}
unresolved="No repository visible as '@renamed_rules_flutter'"
parsing="there were errors parsing the target pattern"

cd e2e/packages
analyse base
base=$code
! grep -qF "$parsing" "$root/base.log" || { echo "ERROR: the base has the error too"; exit 1; }
cd "$root"
git apply "$patches/flutter-macro-labels-test.patch"
git apply "$patches/flutter-macro-labels-fix.patch"
cd e2e/packages

if [ "$RUNNER_OS" = Linux ]; then
  mv REPO.bazel "$root/REPO.saved"
  analyse old
  [ "$code" != 0 ] || { echo "ERROR: //... works without REPO.bazel"; exit 1; }
  grep -qF "$unresolved" "$root/old.log" || { echo "ERROR: another failure"; exit 1; }
  mv "$root/REPO.saved" REPO.bazel
  echo "RESULT: //... fails on the old commit: $unresolved"
fi

analyse new
! grep -qE "renamed_rules_flutter|$parsing" "$root/new.log" || { echo "ERROR: //... still reads the nested module"; exit 1; }
[ "$code" = "$base" ] || { echo "ERROR: exit code $code, $base on the base"; exit 1; }
diff "$root/base.txt" "$root/new.txt" || { echo "ERROR: other targets fail than on the base"; exit 1; }
echo "RESULT: //... no longer reads the nested module, and gives the base's result (exit code $code)"

if [ "$RUNNER_OS" = macOS ]; then
  run test --test_output=errors //asset_bundle/... 2>&1 | tee "$root/test.log"
  grep -qE '^//asset_bundle/tests:macros_in_another_module_test .*PASSED' "$root/test.log" || { echo "ERROR: the new test did not run"; exit 1; }
  echo "RESULT: bazel test //asset_bundle/... passes, $(grep -cE '^//asset_bundle.* PASSED' "$root/test.log") tests"
fi

external=$(bazel $startup info $opts output_base)/external
for repo in "$external"/*flutter_android_emulator* "$external"/*android_system_image*; do
  [ ! -e "$repo" ] || { echo "ERROR: fetched $repo"; exit 1; }
done
