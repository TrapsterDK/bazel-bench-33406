# go_test fails if there is nothing to run, on top of the stacked PR.
set -eu
. ../bench/bazel-review/test-then-fix.sh
fails_then_passes rules-go-empty-test //tests/core/go_test:empty_test "expected bazel test to fail with exit code 3"
# The change affects every go_test, so run all of them.
run test --keep_going --test_output=errors -- //... -//docs:all
cd tests/bcr
run test --allow_yanked_versions=all --keep_going --test_output=errors //...
