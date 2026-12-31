# Strict deps with the ast method check only what the Scala 2 sources name.
set -eu
. ../bench/bazel-review/test-then-fix.sh
# The nested builds of the tests fill the disk of the runner.
sudo rm -rf /usr/local/lib/android /usr/share/dotnet /opt/ghc
fails_then_passes rules-scala-strict-deps //third_party/dependency_analyzer/src/test:ast_used_jar_finder_test "strict deps ignore an inferred type"
for version in 2.12.21 2.13.18; do
  run test --keep_going --test_output=errors --repo_env=SCALA_VERSION=$version //third_party/dependency_analyzer/...
  echo "OK: Scala $version"
done

run test --keep_going --test_output=errors --local_resources=nested_bazel=2 \
  //test/strict_dependency/... //test/missing_direct_deps/... //test/scala_binary_missing_direct_deps/... \
  //test/plus_one_deps/... //test/unused_dependency_checker/... //test/compiler_dependency_tracker/... \
  //test/dependency_analyzer/... //test/toolchains/...
# The CI of the project builds the tree with this toolchain, which uses strict deps with the ast method.
run build --keep_going --build_tag_filters=-skip-toolchain-sweep --extra_toolchains=//scala:minimal_direct_source_deps -- //test/...
run test --test_output=errors //test/reproducibility:build_is_identical_test
# The analyzer for Scala 3 doesn't change, but the test file is shared.
run test --test_output=errors --repo_env=SCALA_VERSION=3.3.9 //third_party/dependency_analyzer/src/test:ast_used_jar_finder_test
