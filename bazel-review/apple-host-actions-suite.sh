# Sourced. The analysis tests of the module map action: on the base, without path mapping, and with the change.
suite=//test:apple_genrule_platform_tests
suite_fails() {
  local name="$1" text="$2" rc=0
  b test --keep_going --test_output=errors "$suite" > "$log" 2>&1 || rc=$?
  tail -40 "$log" | cut -c1-600
  # 3: the build worked and a test failed.
  if [ "$rc" = 3 ] && [ "$(grep -cE '^//test:.* FAILED' "$log")" = 1 ] &&
    grep -qE '_modulemap_linux_first_test .*FAILED' "$log" && grep -q -- "$text" "$log"; then
    echo "RESULT analysis tests, $name: only the module map test fails, as expected"
  else
    echo "RESULT analysis tests, $name: exit $rc, not the expected failure"; status=1
  fi
}
use test
suite_fails "base" APPLE_SDK_PLATFORM
use test fix
sed -i.orig 's/{"supports-path-mapping": "1"}/{}/' crosstool/layering_check_modulemap.bzl
if grep -q supports-path-mapping crosstool/layering_check_modulemap.bzl; then exit 1; fi
rm crosstool/layering_check_modulemap.bzl.orig
suite_fails "change without path mapping" 'bazel-out/cfg/bin/crosstool/layering_check.modulemap'
use test fix
rc=0
b test "$suite" > "$log" 2>&1 || rc=$?
tail -20 "$log" | cut -c1-600
passed=$(grep -cE '^//test:.* PASSED' "$log" || true)
echo "RESULT analysis tests with the change: exit $rc, $passed passed"
[ "$rc" = 0 ] && [ "$passed" -gt 0 ] || status=1
