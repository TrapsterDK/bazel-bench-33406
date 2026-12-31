set -eu
netstat -rn -f inet6 | grep '^default' || true
sed -i '' 's/if TestBase.IsDarwin() and _HasIpv6DefaultRoute():/if False:/' src/test/py/bazel/test_base.py
git diff --exit-code && { echo "test_base.py did not change"; exit 1; }
bazel test --noannounce_rc --color=no --curses=no --show_progress_rate_limit=60 --test_output=errors --keep_going \
  //src/test/java/com/google/devtools/build/lib/bazel/repository/cache:RepositoryCacheTests \
  //src/test/java/com/google/devtools/build/lib/bazel:BazelRepositoryModuleTest \
  //src/test/java/com/google/devtools/build/lib/bazel/repository:RepositoryTests \
  //src/test/java/com/google/devtools/build/lib/bazel/repository/downloader:DownloaderTestSuite \
  //src/test/java/com/google/devtools/build/lib/runtime:RuntimeTests \
  //src/test/cpp:blaze_util_test \
  //src/test/py/bazel:bazel_server_mode_test \
  //src/test/py/bazel:repo_contents_cache_test \
  //src/test/py/bazel:bazel_vendor_test
