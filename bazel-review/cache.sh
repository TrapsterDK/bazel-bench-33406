source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
D=$P/../bazel-review
git apply "$D/cache.patch" || exit 1
tests //src/test/java/com/google/devtools/build/lib/bazel/repository/cache:RepositoryCacheTests \
  //src/test/py/bazel:repo_contents_cache_test
code=$?
echo "RESULT with exit=$code"
exit $code
