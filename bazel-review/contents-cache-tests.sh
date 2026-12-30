set -eu
bazel test --noannounce_rc --color=no --curses=no --show_progress_rate_limit=60 --test_output=errors --keep_going \
  //src/test/java/com/google/devtools/build/lib/bazel/repository/cache:RepositoryCacheTests \
  //src/test/java/com/google/devtools/build/lib/runtime:RuntimeTests \
  //src/test/java/com/google/devtools/build/lib/server:ServerTests \
  //src/test/cpp:blaze_util_test \
  //src/test/py/bazel:bazel_server_mode_test \
  //src/test/py/bazel:repo_contents_cache_test
