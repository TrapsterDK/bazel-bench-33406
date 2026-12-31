source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
[ "${RUNNER_OS:-}" = Windows ] || sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /opt/hostedtoolcache/CodeQL
export ANDROID_HOME= ANDROID_NDK_HOME=
git apply "$P/../bazel-review/genquery-scope.patch" || exit 1
java=//src/test/java/com/google/devtools/build/lib
if [ "${RUNNER_OS:-}" = Windows ]; then
  tests $java/buildtool:GenQueryIntegrationTest $java/buildtool:SkymeldBuildIntegrationTest $java/buildtool:MiscAnalysisTest
else
  tests $java/skyframe/rewinding:RewindingTest $java/analysis:BuildViewTest $java/analysis:AnalysisCachingTest \
    $java/skyframe:SequencedSkyframeExecutorTest $java/buildtool:EnvironmentRestrictedBuildTest \
    $java/buildtool:TransitiveTargetCounterIntegrationTest $java/buildtool:OutputArtifactConflictTest \
    $java/metrics:MetricsCollectorTest $java/remote:BuildWithoutTheBytesIntegrationTest \
    $java/skyframe/serialization/analysis:BazelSkycacheIntegrationTest \
    //src/test/shell/integration:bazel_query_test //src/test/py/bazel:remote_repo_contents_cache_rewinding_test
fi
