# The npm hub keeps the package links as data, on top of the stacked PR.
set -eu
. ../bench/bazel-review/test-then-fix.sh
# A lockfile of e2e/pnpm_lockfiles names a public repository by its ssh URL, and there is no key here.
git config --global --add url.https://github.com/.insteadOf ssh://git@github.com/
git config --global --add url.https://github.com/.insteadOf ssh://git@github.com:
git config --global --add url.https://github.com/.insteadOf git@github.com:

test=//npm/private/test:npm_defs_loads_test
code=0
git apply "$patches/rules-js-hub-links-test.patch"
run test --test_output=errors $test > "$RUNNER_TEMP/base.log" 2>&1 || code=$?
tail -n 60 "$RUNNER_TEMP/base.log"
[ "$code" = 3 ] || { echo "ERROR: exit code $code without the fix, not 3"; exit 1; }
grep -q "does not load any links code from the hub repository" "$RUNNER_TEMP/base.log" || { echo "ERROR: failed for another reason"; exit 1; }
echo "OK: fails without the fix"
git apply "$patches/rules-js-hub-links-fix.patch"
# The running server once kept the old npm_import.bzl after the patch.
bazel shutdown
run test --test_output=errors $test
echo "OK: passes with the fix"
run test --keep_going --test_output=errors //npm/private/test/...
for workspace in npm_translate_lock_disable_hooks npm_translate_lock_empty npm_translate_lock_replace_packages npm_translate_lock_multi pnpm_lockfiles pnpm_workspace pnpm_workspace_rerooted; do
  (cd "e2e/$workspace" && run test --keep_going --test_output=errors //...)
done
