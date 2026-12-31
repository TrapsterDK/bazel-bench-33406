# scala_test fails if its suites contain no tests: the new test, and other Scala versions.
set -eu
change=rules-scala-empty-test
. ../bench/bazel-review/rules-scala-part.sh
fails_then_passes rules-scala-empty-test //test/scala_test_without_tests:no_tests_test "to fail, but it succeeded"

for version in 2.13.18 3.3.9 3.10.1; do
  code=0
  run test --test_output=errors --repo_env=SCALA_VERSION=$version //test/scala_test_without_tests:no_tests > version.log 2>&1 || code=$?
  tail -n 30 version.log
  [ "$code" = 3 ] || { echo "ERROR: exit code $code with Scala $version, not 3"; exit 1; }
  grep -q "contains no tests" version.log || { echo "ERROR: failed for another reason"; exit 1; }
  rm version.log
  run test --test_output=errors --repo_env=SCALA_VERSION=$version //test/scala_test_without_tests:ignored_test //test/scala_test_premature_exit:passes
  echo "OK: Scala $version"
done
echo "RESULT $change, new test and Scala versions: passed"
