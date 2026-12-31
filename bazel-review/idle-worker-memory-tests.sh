sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0
source "$(dirname "${BASH_SOURCE[0]}")/shell-tests-rerun.sh"
I=//src/test/shell/integration
J=//src/test/java/com/google/devtools/build/lib
rerun idle-worker-memory $I:bazel_worker_multiplexer_test $I:bazel_worker_test $I:bazel_json_worker_test \
  $I:bazel_sandboxed_worker_test $I:bazel_hardened_sandboxed_worker_test $I:bazel_worker_with_cgroups_test \
  $I:bazel_sandboxed_worker_with_cgroups_test \
  $J/exec/local:LocalSpawnRunnerTest $J/sandbox:SpawnRunnerTests $J/standalone:StandaloneTests
