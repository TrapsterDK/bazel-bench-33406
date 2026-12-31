source "$(dirname "${BASH_SOURCE[0]}")/shell-tests-rerun.sh"
I=//src/test/shell/integration
rerun tracking-default $I:bazel_worker_test $I:bazel_json_worker_test $I:bazel_sandboxed_worker_test \
  $I:bazel_sandboxed_worker_with_cgroups_test $I:bazel_hardened_sandboxed_worker_test $I:bazel_worker_multiplexer_test
