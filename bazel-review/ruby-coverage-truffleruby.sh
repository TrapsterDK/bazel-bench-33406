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

  # Coverage.peek_result gives SimpleCov a result it cannot read here, also without the change.
  spec=spec/coverage_spec.rb
  sed -i "s/Coverage.result(stop: false, clear: false)/Coverage.peek_result/; s/'COVERAGE_DIR' => dir,/& 'COVERAGE_OUTPUT_FILE' => File.join(dir, 'ruby.dat'),/" $spec
  [[ $(grep -c "Coverage.peek_result\|COVERAGE_OUTPUT_FILE" $spec) == 2 ]]
  must_fail 'no implicit conversion of String into Integer' b test --test_output=errors --test_arg=--example --test_arg='before it ends' //spec:coverage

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
