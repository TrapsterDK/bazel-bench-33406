# scala_test fails if its suites contain no tests.
set -eu
. ../bench/bazel-review/test-then-fix.sh
# The nested builds of the tests fill the disk of the runner.
sudo rm -rf /usr/local/lib/android /usr/share/dotnet /opt/ghc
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

# The change affects every scala_test, so run what the CI of the project runs.
run test --keep_going --test_output=errors --local_resources=nested_bazel=2 -- //... -//test_expect_failure/...
run test --test_output=errors //test/reproducibility:build_is_identical_test
