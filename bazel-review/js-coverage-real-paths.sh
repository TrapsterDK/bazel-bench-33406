source "$(dirname "$0")/b12-common.sh" js

flags=(--nocache_test_results --test_output=errors)
if [[ $RUNNER_OS == Windows ]]; then
  # The preset turns it off, and Bazel 7 looks for collect_coverage.sh there on Windows.
  flags+=(--enable_runfiles --legacy_external_runfiles)
else
  # Always off on Windows.
  flags+=(--test_env=JS_BINARY__PATCH_NODE_FS=0)
fi

report() {
  tr -d '\r' <bazel-testlogs/test/coverage.dat
  tr -d '\r' <bazel-testlogs/test/coverage.dat | grep -qx 'FNDA:1,covered' || { echo "covered() not reported as executed"; return 1; }
}

unit_tests() {
  b coverage --nocache_test_results --test_output=errors "$@"
}

if [[ $RUNNER_OS != Windows ]]; then
  use coverage-real-paths.test
  must_fail "expected 'FN:1,transpiledCovered'" unit_tests //js/private/test/coverage:real_path
fi

use coverage-real-paths.test
cd e2e/coverage
must_pass b coverage "${flags[@]}" //:test
must_fail 'covered\(\) not reported' report

use coverage-real-paths
cd e2e/coverage
must_pass b coverage "${flags[@]}" //:test //:first_party_jslib_test
must_pass report

if [[ $RUNNER_OS != Windows ]]; then
  cd "$root"
  must_pass unit_tests //js/private/test/coverage/... //js/private/coverage:all
  must_pass unit_tests --experimental_split_coverage_postprocessing --experimental_fetch_all_coverage_outputs //js/private/test/coverage/...
  cd e2e/coverage
  must_pass ./test.sh
fi
