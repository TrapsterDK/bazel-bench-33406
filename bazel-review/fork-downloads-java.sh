set -u
sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /opt/hostedtoolcache/CodeQL
export ANDROID_HOME= ANDROID_NDK_HOME=
bazel test --noannounce_rc --color=no --curses=no --show_progress_rate_limit=60 --test_output=errors --keep_going --build_tests_only --verbose_failures --local_test_jobs=2 \
  //src/test/java/com/google/devtools/build/lib/skyframe/rewinding:RewindingTest \
  //src/test/java/com/google/devtools/build/lib/remote:DiskCacheIntegrationTest //src/test/java/com/google/devtools/build/lib/remote:RemoteModuleIntegrationTest
code=$?
df -h / | tail -1
echo "RESULT $(git rev-parse HEAD) exit=$code"
exit "$code"
