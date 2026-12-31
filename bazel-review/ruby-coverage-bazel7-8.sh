source "$(dirname "$0")/ruby/common.sh"

report() { grep 'SF:.*lib/gem/add.rb' bazel-testlogs/spec/add/coverage.dat || { echo "no report"; return 1; }; }

example() {
  use "$1"
  cd examples/gem
  echo 4.0.7 >.ruby-version
}

for version in 7.x 8.x; do
  export USE_BAZEL_VERSION=$version
  example split-coverage-postprocessing.test
  must_pass b version
  grep "^Build label: ${version%x}" "$log"
  must_pass b coverage //spec:add
  must_fail 'no report' report

  example split-coverage-postprocessing
  must_pass b coverage //spec:add //spec:plain
  must_pass report
  must_pass b coverage --noexperimental_split_coverage_postprocessing --noexperimental_fetch_all_coverage_outputs //spec:add //spec:plain
  must_pass report
  must_pass b test --nocache_test_results --test_output=errors //spec:coverage
done
