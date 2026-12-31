source "$(dirname "$0")/ruby/common.sh"

report() { grep 'SF:.*lib/gem/add.rb' bazel-testlogs/spec/add/coverage.dat || { echo "no report"; return 1; }; }

for ruby in 4.0.7 jruby-10.1.2.0; do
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

  # A test that writes to Bazel's file itself keeps its report.
  echo "SimpleCov::Formatter::LcovFormatter.config.single_report_path = ENV['COVERAGE_OUTPUT_FILE'] if ENV['COVERAGE_OUTPUT_FILE']" >>spec/add_spec.rb
  must_pass b coverage --noexperimental_split_coverage_postprocessing --noexperimental_fetch_all_coverage_outputs //spec:add
  must_pass report
done

echo "=== Bazel 10 with its own defaults"
export USE_BAZEL_VERSION=10.0.0rc5
bazel10() {
  use "$1"
  cd examples/gem
  sed -i.bak '/^coverage --experimental/d' .bazelrc
  echo 4.0.7 >.ruby-version
}
if [[ $RUNNER_OS != Windows ]]; then
  bazel10 split-coverage-postprocessing.test
  must_pass b coverage //spec:add
  must_fail 'no report' report
fi
bazel10 split-coverage-postprocessing
must_pass b coverage //spec:add //spec:plain
must_pass report
