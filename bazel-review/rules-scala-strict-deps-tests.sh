# Strict deps with the ast method: the dependency tests, which start a nested Bazel, and the lint check.
set -euo pipefail
change=rules-scala-strict-deps
. ../bench/bazel-review/rules-scala-part.sh
apply_change
code=0
run test --keep_going --test_output=errors --local_resources=nested_bazel=2 \
  //test/strict_dependency/... //test/missing_direct_deps/... //test/scala_binary_missing_direct_deps/... \
  //test/plus_one_deps/... //test/unused_dependency_checker/... //test/compiler_dependency_tracker/... \
  //test/dependency_analyzer/... //test/toolchains/... //src/... | tee tests.log || code=$?
[ "$code" = 0 ] || exit "$code"
echo "RESULT $change, dependency tests: passed ($(grep -Ec '^//.* PASSED' tests.log) targets)"
rm tests.log
run run //tools:lint_check
echo "RESULT $change, lint: passed"
