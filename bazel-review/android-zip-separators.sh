set -euo pipefail
. ../bench/bazel-review/test-then-fix.sh
tests=//src/tools/javatests/com/google/devtools/build/android
if [ "$RUNNER_OS" = Windows ]; then
  # Another case, testNonexistentAarMetadataPath, fails on Windows with and without this change.
  all=$opts
  opts="$all --test_filter=testFullIntegration"
  fails_then_passes android-zip-separators $tests:AarGeneratorActionTest 'res\\values'
  opts=$all
  git apply -R "$patches/android-zip-separators-test.patch" "$patches/android-zip-separators-fix.patch"
  fails_then_passes android-zip-separators $tests/idlclass:IdlClassTest 'c\\g\\Bar'
else
  git apply "$patches/android-zip-separators-test.patch" "$patches/android-zip-separators-fix.patch"
  run test --test_output=errors $tests:AarGeneratorActionTest $tests/idlclass:IdlClassTest
fi
