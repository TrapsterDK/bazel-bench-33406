source "$(dirname "${BASH_SOURCE[0]}")/proof.sh"
proof genquery-scope //src/test/java/com/google/devtools/build/lib/buildtool:GenQueryIntegrationTest testScopeDiscardedWithoutIncrementalState "expected to be false" \
  //src/test/java/com/google/devtools/build/lib/buildtool:SkymeldBuildIntegrationTest //src/test/java/com/google/devtools/build/lib/buildtool:MiscAnalysisTest \
  //src/test/shell/integration:discard_analysis_cache_test //src/test/shell/integration:discard_graph_edges_test
