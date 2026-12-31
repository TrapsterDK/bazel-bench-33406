# Strict deps with the ast method check only what the Scala 2 sources name: the analyzer.
set -eu
change=rules-scala-strict-deps
. ../bench/bazel-review/rules-scala-part.sh
fails_then_passes rules-scala-strict-deps //third_party/dependency_analyzer/src/test:ast_used_jar_finder_test "strict deps ignore an inferred type"
for version in 2.12.21 2.13.18; do
  run test --keep_going --test_output=errors --repo_env=SCALA_VERSION=$version //third_party/dependency_analyzer/...
  echo "OK: Scala $version"
done
# The analyzer for Scala 3 doesn't change, but the test file is shared.
run test --test_output=errors --repo_env=SCALA_VERSION=3.3.9 //third_party/dependency_analyzer/src/test:ast_used_jar_finder_test
echo "RESULT $change, analyzer: passed"
