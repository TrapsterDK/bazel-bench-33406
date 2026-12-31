source "$(dirname "${BASH_SOURCE[0]}")/shell-tests-rerun.sh"
I=//src/test/shell/integration
rerun tracking-outside $I:bazel_worker_with_cgroups_test $I:config_stripped_outputs_test \
  //src/test/java/com/google/devtools/build/lib/sandbox:SpawnRunnerTests
