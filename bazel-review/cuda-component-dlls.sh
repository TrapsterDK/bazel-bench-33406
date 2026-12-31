set -euo pipefail
. ../bench/bazel-review/test-then-fix.sh
bazel() { command bazel "$1" --noannounce_rc "${@:2}"; }
export -f bazel
test=tests/integration/toolchain_windows_arm64/test.sh

bash $test
echo "OK: the test passes before this change"
git apply "$patches/cuda-component-dlls-test.patch"
code=0
bash -x $test > base.log 2>&1 || code=$?
tail -n 5 base.log
[ "$code" = 1 ] || { echo "ERROR: exit code $code without the fix, not 1"; exit 1; }
tail -n 1 base.log | grep -q 'bin/arm64' || { echo "ERROR: failed for another reason"; exit 1; }
rm base.log
git apply "$patches/cuda-component-dlls-fix.patch"
bash $test
echo "OK: the test passes with the fix"
command bazel test --noannounce_rc --test_output=errors //tests/...
