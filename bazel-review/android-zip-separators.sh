set -euo pipefail
. ../bench/bazel-review/test-then-fix.sh
java=//src/tools/javatests/com/google/devtools/build/android
ziputils=//src/common/golang:ziputils_test
nativelib=//src/tools/ak/nativelib:nativelib_test
repack=//src/tools/ak/repack:repack_test
bucketize=//src/tools/ak/bucketize:bucketize_test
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
  all=$opts
  # The two tests of the entry names; the others have not been tried on Windows.
  opts="$all --test_filter=TestPathResSuffix|TestCollectValues"
  fails_then_passes android-zip-separators $bucketize '= "java/com/example/res/values/strings.xml"'
  opts=$all
  unpatch
  # Another case, testNonexistentAarMetadataPath, fails on Windows with and without this change.
  opts="$all --test_filter=testFullIntegration"
  fails_then_passes android-zip-separators $java:AarGeneratorActionTest 'res\\values'
  opts=$all
  unpatch
  fails_then_passes android-zip-separators $java/idlclass:IdlClassTest 'c\\g\\Bar'
else
  git apply "$patches/android-zip-separators-test.patch" "$patches/android-zip-separators-fix.patch"
  run test --test_output=errors $java:AarGeneratorActionTest $java/idlclass:IdlClassTest \
    $ziputils //src/tools/ak/nativelib/... //src/tools/ak/repack/... $bucketize //src/tools/ak/link/...
fi
echo "RESULT: all passed"
