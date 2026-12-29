# The tests of the cache on a base that windows-2022 can build with its own compiler.
head_patch=limits-old-base
source "$(dirname "${BASH_SOURCE[0]}")/limits-common.sh"
t=//src/test/py/bazel:repo_contents_cache_test
worker=--test_filter=RepoContentsCacheTest.testWorkerRestartedAfterTheDiskWasLow
check cache 0 //src/test/java/com/google/devtools/build/lib/bazel/repository/cache:RepositoryCacheTests
check integration 0 $t --test_sharding_strategy=explicit
# The test has to pass without the change of LocalRepoContentsCache too.
git apply -R "$D/limits-moves.patch" && check worker-test-without-the-cache-change 0 $t $worker
git checkout -q -- src
# The previous version waits for an empty cache. On Windows, the JDK of the idle workers stays, so it
# never ends.
never_ends=0
[ "$RUNNER_OS" != Windows ] || never_ends=3
git apply "$D/limits-old-worker-test.patch" &&
  check worker-test-that-waits-for-an-empty-cache $never_ends $t $worker --test_timeout=900
finish
