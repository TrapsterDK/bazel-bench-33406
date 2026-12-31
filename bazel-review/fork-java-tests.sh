set -u
sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /opt/hostedtoolcache/CodeQL
export ANDROID_HOME= ANDROID_NDK_HOME=
java=//src/test/java/com/google/devtools/build/lib
bazel test --noannounce_rc --color=no --curses=no --show_progress_rate_limit=60 --test_output=errors --keep_going --build_tests_only --verbose_failures \
  $java/bazel:BazelRepositoryModuleTest $java/bazel/repository:RepositoryTests $java/bazel/repository/cache:RepositoryCacheTests $java/bazel/repository/cache:DownloadCacheGcIntegrationTest \
  $java/analysis:BuildViewTest $java/skyframe:SequencedSkyframeExecutorTest $java/buildtool:QueryIntegrationTest \
  $java/query2/engine:AllTests $java/query2/common:QueryTransitivePackagePreloaderTest $java/query2/common:QueryPreloadingTest \
  $java/actions:ActionsTests $java/worker:WorkerTests $java/metrics:PsInfoCollectorTest
