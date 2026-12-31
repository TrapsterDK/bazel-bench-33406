# Sourced after apply_change: sweep <toolchain> runs the tests of //test/... with that toolchain.
# Tests with a nested Bazel are left out: it uses its own default toolchain.
sweep() {
  run test --keep_going --test_output=errors --jobs=4 --local_test_jobs=2 --worker_max_instances=2 \
    --test_tag_filters=-skip-toolchain-sweep,-resources:nested_bazel:1 --extra_toolchains=$1 -- //test/... | tee sweep.log
  local count=$(grep -Ec '^//.* PASSED' sweep.log || true)
  [ "$count" -gt 0 ] || { echo "ERROR: no tests ran"; exit 1; }
  echo "RESULT $change, tests with $1: passed ($count targets)"
}
