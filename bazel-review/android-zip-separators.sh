set -euo pipefail
. ../bench/bazel-review/test-then-fix.sh
java=//src/tools/javatests/com/google/devtools/build/android
ziputils=//src/common/golang:ziputils_test
nativelib=//src/tools/ak/nativelib:nativelib_test
repack=//src/tools/ak/repack:repack_test
unpatch() {
  git apply -R "$patches/android-zip-separators-test.patch" "$patches/android-zip-separators-fix.patch"
}
if [ "$RUNNER_OS" = Windows ]; then
  fails_then_passes android-zip-separators $ziputils 'a\\\\b\\\\c.txt'
  unpatch
  fails_then_passes android-zip-separators $nativelib 'lib\\x86\\dummy.so'
  unpatch
  fails_then_passes android-zip-separators $repack 'com\\\\google'
  unpatch
  # Another case, testNonexistentAarMetadataPath, fails on Windows with and without this change.
  all=$opts
  opts="$all --test_filter=testFullIntegration"
  fails_then_passes android-zip-separators $java:AarGeneratorActionTest 'res\\values'
  opts=$all
  unpatch
  fails_then_passes android-zip-separators $java/idlclass:IdlClassTest 'c\\g\\Bar'
else
  git apply "$patches/android-zip-separators-test.patch" "$patches/android-zip-separators-fix.patch"
  run test --test_output=errors $java:AarGeneratorActionTest $java/idlclass:IdlClassTest \
    $ziputils //src/tools/ak/nativelib/... //src/tools/ak/repack/... //src/tools/ak/link/...
fi
echo "RESULT: all passed"
