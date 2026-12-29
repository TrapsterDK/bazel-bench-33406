source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
py=//src/test/py/bazel:remote_repo_contents_cache_test
names="testHitReadByLocalActionIsSharedThroughLocalRepoContentsCache
testHitReadInPartByLocalActionDownloadsNothingElse
testMaterializedHitIsSharedThroughLocalRepoContentsCache"
new() {
  for name in $names; do
    timed "$1-$name" $py "--test_filter=RemoteRepoContentsCacheTest.$name"
  done
}
git apply "$P/share.patch" || exit 1
timed with-overlay //src/test/java/com/google/devtools/build/lib/remote:RemoteTests --test_filter=RemoteExternalOverlayFileSystemTest
timed with-cache //src/test/java/com/google/devtools/build/lib/bazel/repository/cache:RepositoryCacheTests
timed with-all $py
for i in 1 2 3; do new "with-$i"; done
git checkout -q HEAD -- src/main
git status --short
for i in 1 2 3; do new "without-$i"; done
