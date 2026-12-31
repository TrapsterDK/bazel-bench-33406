set -euo pipefail
. ../bench/bazel-review/test-then-fix.sh
java=//src/tools/javatests/com/google/devtools/build/android
nativelib=//src/tools/ak/nativelib:nativelib_test
unpatch() {
  git apply -R "$patches/android-zip-separators-test.patch" "$patches/android-zip-separators-fix.patch"
}
if [ "$RUNNER_OS" = Windows ]; then
  fails_then_passes android-zip-separators $nativelib 'lib\\x86\\dummy.so'
  echo "RESULT: nativelib_test fails without the fix and passes with it"
  unpatch
  # Another case, testNonexistentAarMetadataPath, fails on Windows with and without this change.
  all=$opts
  opts="$all --test_filter=testFullIntegration"
  fails_then_passes android-zip-separators $java:AarGeneratorActionTest 'res\\values'
  echo "RESULT: AarGeneratorActionTest.testFullIntegration fails without the fix and passes with it"
  opts=$all
  unpatch
  fails_then_passes android-zip-separators $java/idlclass:IdlClassTest 'c\\g\\Bar'
  echo "RESULT: IdlClassTest fails without the fix and passes with it"
else
  git apply "$patches/android-zip-separators-test.patch" "$patches/android-zip-separators-fix.patch"
  run test --test_output=errors $java:AarGeneratorActionTest $java/idlclass:IdlClassTest $nativelib
fi
echo "RESULT: all passed"
