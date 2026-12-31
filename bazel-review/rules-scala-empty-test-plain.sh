# scala_test fails if its suites contain no tests: all tests that start no nested Bazel.
set -eu
change=rules-scala-empty-test
. ../bench/bazel-review/rules-scala-part.sh
apply_change
run test --keep_going --test_output=errors --test_tag_filters=-resources:nested_bazel:1 -- //... -//test_expect_failure/...
echo "RESULT $change, tests without a nested Bazel: passed"
