set -euo pipefail
. ../bench/bazel-review/test-then-fix.sh
sudo rm -rf /usr/local/lib/android /usr/share/dotnet /opt/ghc
git apply "$patches/rules-scala-analyzer-names.patch"
for version in 2.12.21 2.13.18; do
  run test --keep_going --test_output=errors --repo_env=SCALA_VERSION=$version //third_party/dependency_analyzer/... 2>&1 | tee build.log
  echo "RESULT Scala $version: tests pass, $(grep -c 'deprecated' build.log || true) deprecation lines"
done
if grep -q deprecated build.log; then echo "WRONG: warnings with 2.13.18"; exit 1; fi
run test --keep_going --test_output=errors --local_resources=nested_bazel=2 //test/dependency_analyzer/... //test/unused_dependency_checker/... //test/strict_dependency/...
echo "RESULT nested tests: passed"
