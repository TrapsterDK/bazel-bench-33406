source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
D=$P/../bazel-review
unit=//src/test/java/com/google/devtools/build/lib/bazel/repository/cache:RepositoryCacheTests
py=//src/test/py/bazel:repo_contents_cache_test
git apply "$D/cache.patch" && git apply "$D/cache-keep-values.patch" || exit 1
tests $py --test_filter=RepoContentsCacheTest.testGc_minFreeSpace_keepsTheEntryOfARepoThatCameBack
echo "RESULT values kept exit=$?, expected 3"
git apply -R "$D/cache-keep-values.patch" && git apply -R "$D/cache-main.patch" || exit 1
tests $unit
echo "RESULT without, unit exit=$?, expected 3"
tests $py --test_filter=RepoContentsCacheTest.testGc_minFreeSpace_deletesEntriesOfReposThatNoLongerExist
echo "RESULT without, integration exit=$?, expected 3"
