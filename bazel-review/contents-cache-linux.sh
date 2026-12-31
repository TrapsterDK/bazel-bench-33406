set -u
sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /opt/hostedtoolcache/CodeQL
export ANDROID_HOME= ANDROID_NDK_HOME=
java=//src/test/java/com/google/devtools/build/lib
bazel test --noannounce_rc --color=no --curses=no --show_progress_rate_limit=60 --test_output=errors --keep_going --build_tests_only \
  $java/bazel:BazelRepositoryModuleTest $java/bazel/bzlmod:BzlmodTests //src/test/shell/bazel:bazel_repository_cache_test \
  //src/test/py/bazel:bazel_fetch_test //src/test/py/bazel:bazel_module_test //src/test/py/bazel:remote_repo_contents_cache_test \
  $java/bazel/repository:RepositoryTests $java/bazel/repository/cache:RepositoryCacheTests $java/bazel/repository/downloader:DownloaderTestSuite \
  $java/runtime:RuntimeTests $java/server:ServerTests $java/worker:WorkerTests \
  //src/test/py/bazel:bazel_server_mode_test //src/test/py/bazel:repo_contents_cache_test //src/test/py/bazel:bazel_vendor_test
