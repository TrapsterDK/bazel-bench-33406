set -u
sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /opt/hostedtoolcache/CodeQL
export ANDROID_HOME= ANDROID_NDK_HOME=
java=//src/test/java/com/google/devtools/build/lib
bazel test --noannounce_rc --color=no --curses=no --show_progress_rate_limit=60 --test_output=errors --keep_going --build_tests_only --verbose_failures \
  $(printf "//src/test/shell/integration:%s " aquery_test bazel_query_test configured_query_test bazel_worker_test bazel_worker_with_cgroups_test bazel_worker_multiplexer_test bazel_json_worker_test bazel_sandboxed_worker_test bazel_sandboxed_worker_with_cgroups_test bazel_hardened_sandboxed_worker_test)
