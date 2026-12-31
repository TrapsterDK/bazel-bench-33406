set -euo pipefail
. ../bench/bazel-review/test-then-fix.sh
tests=//src/tools/javatests/com/google/devtools/build/android/aapt2
if [ "$RUNNER_OS" = Windows ]; then
  fails_then_passes android-asset-separators $tests:ResourceLinkerTest testLink_backslashesInAssetNames_becomeSlashesOnlyOnWindows
else
  git apply "$patches/android-asset-separators-test.patch" "$patches/android-asset-separators-fix.patch"
fi
run test --test_output=errors $tests/...
