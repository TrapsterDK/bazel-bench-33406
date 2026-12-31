source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
java=//src/test/java/com/google/devtools/build/lib
tests $java/bazel:BazelRepositoryModuleTest $java/bazel/repository/downloader:DownloaderTestSuite $java/worker:WorkerTests $java/bazel/repository:RepositoryTests $java/bazel/repository/cache:RepositoryCacheTests $java/runtime:RuntimeTests $java/server:ServerTests \
  //src/test/cpp:blaze_util_test //src/test/py/bazel:bazel_server_mode_test //src/test/py/bazel:repo_contents_cache_test //src/test/py/bazel:bazel_vendor_test
code=$?
echo "RESULT with exit=$code"
exit $code
