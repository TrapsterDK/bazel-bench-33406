set -euo pipefail
. ../bench/bazel-review/test-then-fix.sh
tests=//src/tools/javatests/com/google/devtools/build/android
if [ "$RUNNER_OS" = Windows ]; then
  fails_then_passes android-zip-separators $tests:AarGeneratorActionTest 'res\\values'
  git apply -R "$patches/android-zip-separators-test.patch" "$patches/android-zip-separators-fix.patch"
  fails_then_passes android-zip-separators $tests/idlclass:IdlClassTest 'c\\g\\Bar'
else
  git apply "$patches/android-zip-separators-test.patch" "$patches/android-zip-separators-fix.patch"
fi
run test --test_output=errors $tests:AarGeneratorActionTest $tests/idlclass:IdlClassTest
