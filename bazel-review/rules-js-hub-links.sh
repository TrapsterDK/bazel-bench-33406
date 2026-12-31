# The npm hub keeps the package links as data, on top of the stacked PR.
set -eu
. ../bench/bazel-review/test-then-fix.sh
# A lockfile of e2e/pnpm_lockfiles names a public repository by its ssh URL, and there is no key here.
git config --global --add url.https://github.com/.insteadOf ssh://git@github.com/
git config --global --add url.https://github.com/.insteadOf ssh://git@github.com:
git config --global --add url.https://github.com/.insteadOf git@github.com:

fails_then_passes rules-js-hub-links //npm/private/test:npm_defs_loads_test "does not load any links code from the hub repository"
run test --keep_going --test_output=errors //npm/private/test/...
for workspace in npm_translate_lock_disable_hooks npm_translate_lock_empty npm_translate_lock_replace_packages npm_translate_lock_multi pnpm_lockfiles pnpm_workspace pnpm_workspace_rerooted; do
  (cd "e2e/$workspace" && run test --keep_going --test_output=errors //...)
done
