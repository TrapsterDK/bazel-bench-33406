# npm_translate_lock hubs share package repositories, on top of the stacked PR.
set -eu
. ../bench/bazel-review/test-then-fix.sh
# A lockfile of e2e/pnpm_lockfiles names a public repository by its ssh URL, and there is no key here.
git config --global --add url.https://github.com/.insteadOf ssh://git@github.com/
git config --global --add url.https://github.com/.insteadOf ssh://git@github.com:
git config --global --add url.https://github.com/.insteadOf git@github.com:

# Counts the extracted copies of a package that the lockfiles of both apps have.
expect_copies() (
  cd e2e/npm_translate_lock_multi
  run clean --expunge
  run build //app1:node_modules //app2:node_modules
  external=$(bazel $startup info $opts output_base)/external
  ls "$external" | grep 'mkdirp__1\.0\.4$'
  [ "$(ls "$external" | grep -c 'mkdirp__1\.0\.4$')" = "$1" ] || { echo "ERROR: not $1 copies"; exit 1; }
  echo "OK: $1 copies"
)

git apply "$patches/rules-js-share-repos-test.patch"
expect_copies 2
git apply -R "$patches/rules-js-share-repos-test.patch"

fails_then_passes rules-js-share-repos //npm/private/test:shared_package_repo_test "does not link the package from"
expect_copies 1

run test --keep_going --test_output=errors //npm/private/test/...
for workspace in npm_translate_lock_multi pnpm_lockfiles; do
  (cd "e2e/$workspace" && run test --keep_going --test_output=errors //...)
done
