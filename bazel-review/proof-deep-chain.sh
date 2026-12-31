source "$(dirname "${BASH_SOURCE[0]}")/proof.sh"
proof deep-chain //src/test/java/com/google/devtools/build/lib/analysis:BuildViewTest deepDependencyChain StackOverflowError \
  //src/test/java/com/google/devtools/build/lib/buildtool:TransitiveTargetCounterIntegrationTest
