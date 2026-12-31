set -u
sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /opt/hostedtoolcache/CodeQL
export ANDROID_HOME= ANDROID_NDK_HOME=
bazel test --noannounce_rc --test_output=errors --keep_going --build_tests_only --verbose_failures \
  //src/test/py/bazel:repo_contents_cache_test //src/test/py/bazel:remote_repo_contents_cache_test //src/test/py/bazel:bazel_vendor_test
