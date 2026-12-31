# The go_sdk extension works if another module exports it.
set -eu
. ../bench/bazel-review/test-then-fix.sh
git apply "$patches/rules-go-sdk-repos-test.patch"
code=0
(cd tests/bcr && run test --allow_yanked_versions=all //:sdk_from_other_module_test) > "$RUNNER_TEMP/base.log" 2>&1 || code=$?
tail -n 40 "$RUNNER_TEMP/base.log"
[ "$code" != 0 ] || { echo "ERROR: passes without the fix"; exit 1; }
grep -q "io_bazel_rules_go" "$RUNNER_TEMP/base.log" || { echo "ERROR: failed for another reason"; exit 1; }
echo "OK: fails without the fix"

git apply "$patches/rules-go-sdk-repos-fix.patch"
(
  cd tests/bcr
  bazel $startup shutdown
  run test --allow_yanked_versions=all --test_output=errors //:sdk_from_other_module_test
  echo "OK: passes with the fix"
  run test --allow_yanked_versions=all --keep_going --test_output=errors //...
  run build --allow_yanked_versions=all --keep_going @go_default_sdk//...
)
# The other tests need a mingw setup on Windows.
[ "${RUNNER_OS:-}" != Windows ] || exit 0
run test --keep_going --test_output=errors //go/... //tests/core/starlark/... //tests/core/go_download_sdk/... //tests/core/nogo/... //tests/core/cross/...
