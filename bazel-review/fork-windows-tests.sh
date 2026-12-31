source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
java=//src/test/java/com/google/devtools/build/lib
tests $java/bazel/repository/cache:RepositoryCacheTests $java/bazel/repository/cache:DownloadCacheGcIntegrationTest $java/bazel/repository:RepositoryTests \
  $java/worker:WorkerTests $java/actions:ActionsTests $java/query2/common:QueryTransitivePackagePreloaderTest $java/query2/common:QueryPreloadingTest $java/metrics:PsInfoCollectorTest $java/bazel:BazelRepositoryModuleTest \
  //src/test/py/bazel:repo_contents_cache_test //src/test/py/bazel:remote_repo_contents_cache_test //src/test/py/bazel:bazel_vendor_test
code=$?
echo "RESULT with exit=$code"
exit $code
