source "$(dirname "$0")/ruby/common.sh"

report() { grep 'SF:.*lib/gem/add.rb' bazel-testlogs/spec/add/coverage.dat || { echo "no report"; return 1; }; }

for ruby in truffleruby-40.0.0; do
  use split-coverage-postprocessing.test
  cd examples/gem
  echo "$ruby" >.ruby-version
  must_pass b coverage //spec:add //spec:plain
  if [[ $RUNNER_OS == Windows ]]; then
    must_pass report # without a sandbox the report of the test stays in place
  else
    must_fail 'no report' report
  fi

  # The previous version of the change loses the results of processes with other settings.
  use split-coverage-postprocessing.before
  cd examples/gem
  echo "$ruby" >.ruby-version
  must_fail 'got: \[[02], \["1"\]\]' b test --test_output=errors //spec:coverage

  use split-coverage-postprocessing
  cd examples/gem
  echo "$ruby" >.ruby-version
  must_pass b coverage //spec:add //spec:plain
  must_pass report
  must_pass b coverage --noexperimental_split_coverage_postprocessing --noexperimental_fetch_all_coverage_outputs //spec:add //spec:plain
  must_pass report
  must_pass b test --nocache_test_results --test_output=errors ...
done
